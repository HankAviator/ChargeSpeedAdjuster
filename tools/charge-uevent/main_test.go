package main

import (
	"context"
	"testing"
	"time"
)

func TestWatchSharesDelayedChecksAcrossChargingPaths(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	events := make(chan string, 1)
	events <- "usb"
	var checked []string
	watch(ctx, events, nil, func(source string) {
		checked = append(checked, source)
		switch len(checked) {
		case 1:
			// A wireless notification arrives while USB rechecks are pending.
			events <- "wireless"
		case 3:
			cancel()
		}
	})
	if len(checked) != 3 || checked[0] != "usb" || checked[1] != "wireless" || checked[2] != "wireless" {
		t.Fatalf("checks = %v, want one immediate and two shared delayed checks", checked)
	}
}

func TestChargeSource(t *testing.T) {
	for _, tc := range []struct{ packet, want string }{
		{"change@/usb\x00SUBSYSTEM=power_supply\x00POWER_SUPPLY_NAME=usb\x00", "usb"},
		{"remove@/wls\x00POWER_SUPPLY_NAME=wireless\x00SUBSYSTEM=power_supply\x00", "wireless"},
		{"add@/wls\x00SUBSYSTEM=power_supply\x00POWER_SUPPLY_NAME=wireless\x00", "wireless"},
		{"change@/battery\x00SUBSYSTEM=power_supply\x00POWER_SUPPLY_NAME=battery\x00", ""},
		{"change@/usb\x00SUBSYSTEM=usb\x00POWER_SUPPLY_NAME=usb\x00", ""},
		{"change@/usb\x00SUBSYSTEM=power_supply\x00POWER_SUPPLY_NAME=usb_extra\x00", ""},
		{"change@/usb\x00SUBSYSTEM=power_supply\x00POWER_SUPPLY_NAME=usb", ""},
	} {
		if got := chargeSource([]byte(tc.packet)); got != tc.want {
			t.Errorf("chargeSource(%q) = %q, want %q", tc.packet, got, tc.want)
		}
	}
}

func TestRechecksCoalesceBurst(t *testing.T) {
	start := time.Unix(0, 0)
	var pending rechecks
	if !pending.notify(start) {
		t.Fatal("first event did not request an immediate check")
	}
	for i := 1; i < 10; i++ {
		if pending.notify(start.Add(time.Duration(i) * 100 * time.Millisecond)) {
			t.Fatal("duplicate event requested another immediate check")
		}
	}
	if pending.due(start.Add(999*time.Millisecond)) || !pending.due(start.Add(time.Second)) {
		t.Fatal("burst moved the first delayed check")
	}
	if pending.notify(start.Add(2 * time.Second)) {
		t.Fatal("event during pending rechecks requested another immediate check")
	}
	if !pending.due(start.Add(3 * time.Second)) {
		t.Fatal("continued notifications prevented another early check")
	}
	if pending.due(start.Add(4999*time.Millisecond)) || !pending.due(start.Add(5*time.Second)) {
		t.Fatal("last delayed check did not track the latest notification")
	}
	if !pending.next().IsZero() || !pending.notify(start.Add(6*time.Second)) {
		t.Fatal("scheduler did not return to idle after the final check")
	}
}
