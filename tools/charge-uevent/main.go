package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"
)

// Only the kernel multicast group is subscribed. Check the sender as well
// before parsing the NUL-delimited properties.
func chargeSource(packet []byte) string {
	_, fields, _ := bytes.Cut(packet, []byte{0})
	var powerSupply bool
	var name string
	for len(fields) != 0 {
		field, rest, terminated := bytes.Cut(fields, []byte{0})
		if !terminated {
			return ""
		}
		fields = rest
		switch string(field) {
		case "SUBSYSTEM=power_supply":
			powerSupply = true
		case "POWER_SUPPLY_NAME=usb":
			name = "usb"
		case "POWER_SUPPLY_NAME=wireless":
			name = "wireless"
		}
	}
	if powerSupply {
		return name
	}
	return ""
}

func receive(fd int, events chan<- string, failed chan<- error) {
	var packet [16 * 1024]byte
	for {
		n, addr, err := syscall.Recvfrom(fd, packet[:], syscall.MSG_TRUNC)
		var source string
		switch {
		case errors.Is(err, syscall.EINTR):
			continue
		case errors.Is(err, syscall.ENOBUFS):
			// A charging event may have been lost. Recheck and keep listening.
			source = "overrun"
		case err != nil:
			failed <- err
			return
		case n <= len(packet):
			if sender, ok := addr.(*syscall.SockaddrNetlink); ok && sender.Pid == 0 {
				source = chargeSource(packet[:n])
			}
		}
		if source != "" {
			// One queued notification is sufficient: every check reads both
			// live controls. Avoid piling up work while the handler is running.
			select {
			case events <- source:
			default:
			}
		}
	}
}

type rechecks struct {
	early, late time.Time
}

func (r *rechecks) notify(now time.Time) bool {
	idle := r.late.IsZero()
	if r.early.IsZero() {
		r.early = now.Add(time.Second)
	}
	// Keep the early deadline even during a storm, then cover late resets
	// relative to the most recent notification.
	r.late = now.Add(3 * time.Second)
	return idle
}

func (r *rechecks) next() time.Time {
	if !r.early.IsZero() && (r.late.IsZero() || r.early.Before(r.late)) {
		return r.early
	}
	return r.late
}

func (r *rechecks) due(now time.Time) bool {
	next := r.next()
	if next.IsZero() || now.Before(next) {
		return false
	}
	if !r.early.IsZero() && !now.Before(r.early) {
		r.early = time.Time{}
	}
	if !r.late.IsZero() && !now.Before(r.late) {
		r.late = time.Time{}
	}
	return true
}

func watch(ctx context.Context, events <-chan string, failed <-chan error, check func(string)) error {
	var pending rechecks
	var source string
	for ctx.Err() == nil {
		if pending.due(time.Now()) {
			check(source)
			continue
		}
		var timer *time.Timer
		var tick <-chan time.Time
		if next := pending.next(); !next.IsZero() {
			timer = time.NewTimer(time.Until(next))
			tick = timer.C
		}
		var immediate bool
		select {
		case <-ctx.Done():
		case err := <-failed:
			if timer != nil {
				timer.Stop()
			}
			return err
		case source = <-events:
			immediate = pending.notify(time.Now())
		case <-tick:
		}
		if timer != nil {
			timer.Stop()
		}
		if immediate && ctx.Err() == nil {
			check(source)
		}
	}
	return nil
}

func run(ctx context.Context, module string, log *os.File) error {
	fd, err := syscall.Socket(syscall.AF_NETLINK, syscall.SOCK_DGRAM|syscall.SOCK_CLOEXEC, syscall.NETLINK_KOBJECT_UEVENT)
	if err != nil {
		return err
	}
	defer syscall.Close(fd)
	// SO_RCVBUFFORCE is best effort. If the queue overruns, receive triggers
	// a fresh check rather than losing the charging state update silently.
	_ = syscall.SetsockoptInt(fd, syscall.SOL_SOCKET, syscall.SO_RCVBUFFORCE, 4*1024*1024)
	if err := syscall.Bind(fd, &syscall.SockaddrNetlink{Family: syscall.AF_NETLINK, Groups: 1}); err != nil {
		return err
	}
	pidFile := filepath.Join(module, "runtime", "charge-uevent.pid")
	if err := os.WriteFile(pidFile, []byte(fmt.Sprintln(os.Getpid())), 0644); err != nil {
		return err
	}
	events := make(chan string, 1)
	failed := make(chan error, 1)
	go receive(fd, events, failed)

	check := func(source string) {
		// Finish any running check before exiting on SIGTERM so uninstall
		// can wait for the listener and then restore stock values.
		cmd := exec.Command("/system/bin/sh", filepath.Join(module, "charge-event.sh"))
		cmd.Env = append(os.Environ(), "POWER_SUPPLY_NAME="+source)
		cmd.Stdout, cmd.Stderr = log, log
		if err := cmd.Run(); err != nil {
			fmt.Fprintln(log, "ChargeSpeedAdjuster: charging control check:", err)
		}
	}
	fmt.Fprintln(log, "ChargeSpeedAdjuster: listening for charging-path uevents")
	if ctx.Err() == nil {
		check("startup")
	}
	return watch(ctx, events, failed, check)
}

func main() {
	if len(os.Args) != 2 {
		os.Exit(2)
	}
	module := os.Args[1]
	log, err := os.OpenFile(filepath.Join(module, "runtime", "charge-controls.log"), os.O_WRONLY|os.O_APPEND, 0)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer log.Close()
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer stop()
	if err := run(ctx, module, log); err != nil {
		reason := fmt.Sprintf("charging-event listener: %v", err)
		fmt.Fprintln(log, "ChargeSpeedAdjuster: ERROR:", reason)
		status := exec.Command("/system/bin/sh", filepath.Join(module, "module-status.sh"), "fail", "event", reason)
		status.Stdout, status.Stderr = log, log
		_ = status.Run()
		os.Exit(1)
	}
}
