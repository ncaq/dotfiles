package main

import (
	"testing"

	"github.com/mackerelio/checkers"
)

func TestJudge(t *testing.T) {
	single := []string{"test-0"}
	pair := []string{"test-0", "test-1"}
	online := func(name string) runner { return runner{Name: name, Status: "online"} }
	offline := func(name string) runner { return runner{Name: name, Status: "offline"} }
	tests := []struct {
		name       string
		wanted     []string
		found      map[string]runner
		wantStatus checkers.Status
		wantMsg    string
	}{
		{
			name:       "runner is online",
			wanted:     single,
			found:      map[string]runner{"test-0": online("test-0")},
			wantStatus: checkers.OK,
			wantMsg:    "online: test-0",
		},
		{
			name:       "every runner is online",
			wanted:     pair,
			found:      map[string]runner{"test-0": online("test-0"), "test-1": online("test-1")},
			wantStatus: checkers.OK,
			wantMsg:    "online: test-0, test-1",
		},
		{
			name:       "runner is not registered",
			wanted:     single,
			wantStatus: checkers.CRITICAL,
			wantMsg:    "test-0 is not registered",
		},
		{
			name:       "runner is offline",
			wanted:     single,
			found:      map[string]runner{"test-0": offline("test-0")},
			wantStatus: checkers.CRITICAL,
			wantMsg:    "test-0 is offline",
		},
		{
			name:       "one of the runners is online and the other is not",
			wanted:     pair,
			found:      map[string]runner{"test-0": online("test-0")},
			wantStatus: checkers.CRITICAL,
			wantMsg:    "test-1 is not registered",
		},
		{
			name:       "the reasons of every runner are joined",
			wanted:     pair,
			found:      map[string]runner{"test-1": offline("test-1")},
			wantStatus: checkers.CRITICAL,
			wantMsg:    "test-0 is not registered, test-1 is offline",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := judge(tt.wanted, tt.found)
			if got.Status != tt.wantStatus || got.Message != tt.wantMsg {
				t.Errorf("judge() = %v %q, want %v %q", got.Status, got.Message, tt.wantStatus, tt.wantMsg)
			}
		})
	}
}

func TestUnavailable(t *testing.T) {
	wanted := []string{"test-0", "test-1", "test-2"}
	found := map[string]runner{
		"test-0": {Name: "test-0", Status: "online"},
		"test-2": {Name: "test-2", Status: "offline"},
	}
	got := unavailable(wanted, found)
	want := []string{"test-1 is not registered", "test-2 is offline"}
	if len(got) != len(want) || got[0] != want[0] || got[1] != want[1] {
		t.Errorf("unavailable() = %q, want %q", got, want)
	}
}
