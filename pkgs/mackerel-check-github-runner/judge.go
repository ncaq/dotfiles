package main

import (
	"fmt"
	"strings"

	"github.com/mackerelio/checkers"
)

// unavailable lists why the wanted runners cannot take jobs.
func unavailable(wanted []string, found map[string]runner) []string {
	var reasons []string
	for _, name := range wanted {
		r, ok := found[name]
		switch {
		case !ok:
			reasons = append(reasons, name+" is not registered")
		case r.Status != "online":
			reasons = append(reasons, fmt.Sprintf("%s is %s", name, r.Status))
		}
	}
	return reasons
}

// judge decides the result from what GitHub reports about the runners.
func judge(wanted []string, found map[string]runner) *checkers.Checker {
	reasons := unavailable(wanted, found)
	if len(reasons) == 0 {
		return checkers.Ok("online: " + strings.Join(wanted, ", "))
	}
	return checkers.Critical(strings.Join(reasons, ", "))
}
