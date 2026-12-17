package config

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestLoadMigratesTrackerDefaults(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "config.json")
	// Simulate a config written by an older build: only the first few default
	// trackers, no trackersVersion field, plus one user tracker.
	old := Config{
		DownloadDir: filepath.Join(dir, "downloads"),
		Trackers:    []string{"udp://custom.example:6969/announce", DefaultTrackers[0]},
	}
	old.TrackersVersion = 0
	raw, err := json.MarshalIndent(old, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, raw, 0o644); err != nil {
		t.Fatal(err)
	}

	cfg, err := Load(path, filepath.Join(dir, "downloads"))
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.TrackersVersion != trackersVersion {
		t.Fatalf("trackersVersion = %d, want %d", cfg.TrackersVersion, trackersVersion)
	}
	if len(cfg.Trackers) < len(DefaultTrackers)+1 {
		t.Fatalf("expected all defaults + custom tracker, got %d", len(cfg.Trackers))
	}
	has := func(want string) bool {
		for _, tr := range cfg.Trackers {
			if tr == want {
				return true
			}
		}
		return false
	}
	if !has("udp://custom.example:6969/announce") {
		t.Error("user tracker was dropped during migration")
	}
	for _, tr := range DefaultTrackers {
		if !has(tr) {
			t.Errorf("missing default tracker after migration: %s", tr)
		}
	}

	// Migration is persisted, and a second load does not duplicate entries.
	cfg2, err := Load(path, filepath.Join(dir, "downloads"))
	if err != nil {
		t.Fatalf("second Load: %v", err)
	}
	if len(cfg2.Trackers) != len(cfg.Trackers) {
		t.Fatalf("second load changed tracker count: %d -> %d", len(cfg.Trackers), len(cfg2.Trackers))
	}
}

func TestLoadMigratesSeedingDefault(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "config.json")
	// Old default: seed ratio 1.0, no seedingVersion field.
	old := Config{
		DownloadDir:      filepath.Join(dir, "downloads"),
		SeedRatioLimit:   1.0,
		SeedTimeLimitMin: 0,
		Trackers:         append([]string(nil), DefaultTrackers...),
		TrackersVersion:  trackersVersion,
	}
	raw, err := json.MarshalIndent(old, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, raw, 0o644); err != nil {
		t.Fatal(err)
	}
	cfg, err := Load(path, filepath.Join(dir, "downloads"))
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.SeedRatioLimit != 0 || cfg.SeedTimeLimitMin != 0 {
		t.Fatalf("expected no seeding after migration, got ratio=%v time=%d", cfg.SeedRatioLimit, cfg.SeedTimeLimitMin)
	}
	if cfg.SeedingVersion != seedingVersion {
		t.Fatalf("seedingVersion = %d, want %d", cfg.SeedingVersion, seedingVersion)
	}

	// A user-chosen non-default ratio must be preserved.
	custom := old
	custom.SeedRatioLimit = 2.5
	raw2, _ := json.MarshalIndent(custom, "", "  ")
	if err := os.WriteFile(path, raw2, 0o644); err != nil {
		t.Fatal(err)
	}
	cfg2, err := Load(path, filepath.Join(dir, "downloads"))
	if err != nil {
		t.Fatalf("Load custom: %v", err)
	}
	if cfg2.SeedRatioLimit != 2.5 {
		t.Fatalf("custom ratio was overwritten: %v", cfg2.SeedRatioLimit)
	}
}

func TestLoadDefaultsForFreshInstall(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "config.json")
	cfg, err := Load(path, filepath.Join(dir, "downloads"))
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if len(cfg.Trackers) != len(DefaultTrackers) {
		t.Fatalf("fresh install trackers = %d, want %d", len(cfg.Trackers), len(DefaultTrackers))
	}
	if cfg.TrackersVersion != trackersVersion {
		t.Fatalf("trackersVersion = %d, want %d", cfg.TrackersVersion, trackersVersion)
	}
}
