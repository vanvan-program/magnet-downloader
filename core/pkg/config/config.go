// Package config holds user preferences shared by the Windows and Android clients.
package config

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
)

// DefaultTrackers is a small set of well-known public trackers used as a fallback
// in addition to whatever the magnet link carries. Users can edit this list.
var DefaultTrackers = []string{
	"udp://tracker.opentrackr.org:1337/announce",
	"udp://open.stealth.si:80/announce",
	"udp://tracker.torrent.eu.org:451/announce",
	"udp://exodus.desync.com:6969/announce",
	"udp://tracker.openbittorrent.com:6969/announce",
	"udp://explodie.org:6969/announce",
	"udp://tracker.dler.org:6969/announce",
	"udp://open.demonii.com:1337/announce",
	"udp://tracker.tiny-vps.com:6969/announce",
	"udp://tracker.qu.ax:6969/announce",
	"https://tracker.tamersunion.org:443/announce",
	"udp://tracker.bittor.pw:1337/announce",
	"udp://tracker-udp.gbitt.info:80/announce",
	"udp://opentracker.io:6969/announce",
	"udp://tracker.theoks.net:6969/announce",
	"udp://tracker.moeking.me:6969/announce",
}

// trackersVersion is bumped whenever DefaultTrackers grows. Configs saved by
// an older build get the new defaults merged in on load (see Load).
const trackersVersion = 2

// seedingVersion is bumped when the default post-download behaviour changes.
// v1: downloads stop when complete instead of seeding (the old default was a
// seed ratio of 1.0).
const seedingVersion = 1

// Config is the persisted user configuration.
type Config struct {
	DownloadDir       string   `json:"downloadDir"`
	ListenPort        int      `json:"listenPort"`
	DownloadRateLimit int64    `json:"downloadRateLimit"` // bytes/s, 0 = unlimited
	UploadRateLimit   int64    `json:"uploadRateLimit"`   // bytes/s, 0 = unlimited
	SeedRatioLimit    float64  `json:"seedRatioLimit"`    // stop seeding when ratio >= limit, 0 = disabled
	SeedTimeLimitMin  int      `json:"seedTimeLimitMin"`  // stop seeding after N minutes, 0 = disabled
	EnableDHT         bool     `json:"enableDht"`
	EnableUPnP        bool     `json:"enableUpnp"`
	ProxyURL          string   `json:"proxyUrl,omitempty"`
	MetaTimeoutSec    int      `json:"metaTimeoutSec,omitempty"` // seconds, 0 = default (120)
	HideVpnTip        bool     `json:"hideVpnTip,omitempty"`
	Trackers          []string `json:"trackers"`
	TrackersVersion   int      `json:"trackersVersion,omitempty"`
	SeedingVersion    int      `json:"seedingVersion,omitempty"`
	ClipboardWatch    bool     `json:"clipboardWatch"`
	Theme             string   `json:"theme"`    // system | light | dark
	Language          string   `json:"language"` // zh | en
}

// Default returns sensible defaults with downloadDir as the storage location.
func Default(downloadDir string) Config {
	return Config{
		DownloadDir:       downloadDir,
		ListenPort:        0, // random free port
		DownloadRateLimit: 0,
		UploadRateLimit:   0,
		// Finish right after the download: seeding is opt-in via settings.
		SeedRatioLimit:   0,
		SeedTimeLimitMin: 0,
		EnableDHT:        true,
		EnableUPnP:       true,
		ProxyURL:         "",
		MetaTimeoutSec:   120,
		HideVpnTip:       false,
		Trackers:         append([]string(nil), DefaultTrackers...),
		TrackersVersion:  trackersVersion,
		SeedingVersion:   seedingVersion,
		ClipboardWatch:   true,
		Theme:            "system",
		Language:         "zh",
	}
}

// Normalize clamps invalid values back into a usable range.
func (c *Config) Normalize() {
	if c.ListenPort < 0 || c.ListenPort > 65535 {
		c.ListenPort = 0
	}
	if c.DownloadRateLimit < 0 {
		c.DownloadRateLimit = 0
	}
	if c.UploadRateLimit < 0 {
		c.UploadRateLimit = 0
	}
	if c.SeedRatioLimit < 0 {
		c.SeedRatioLimit = 0
	}
	if c.SeedTimeLimitMin < 0 {
		c.SeedTimeLimitMin = 0
	}
	c.ProxyURL = strings.TrimSpace(c.ProxyURL)
	if c.MetaTimeoutSec <= 0 {
		c.MetaTimeoutSec = 120
	} else if c.MetaTimeoutSec < 15 {
		c.MetaTimeoutSec = 15
	} else if c.MetaTimeoutSec > 600 {
		c.MetaTimeoutSec = 600
	}
	switch c.Theme {
	case "system", "light", "dark":
	default:
		c.Theme = "system"
	}
	switch c.Language {
	case "zh", "en":
	default:
		c.Language = "zh"
	}
	if c.Trackers == nil {
		c.Trackers = []string{}
	}
	if c.TrackersVersion < 0 {
		c.TrackersVersion = 0
	}
	if c.SeedingVersion < 0 {
		c.SeedingVersion = 0
	}
}

// Load reads the config file. A missing or corrupt file yields defaults that are
// written back to disk so the user always has a valid file to edit.
func Load(path string, defaultDownloadDir string) (Config, error) {
	cfg := Default(defaultDownloadDir)
	data, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			_ = Save(path, cfg)
			return cfg, nil
		}
		return cfg, err
	}
	if err := json.Unmarshal(data, &cfg); err != nil {
		cfg = Default(defaultDownloadDir)
		_ = Save(path, cfg)
		return cfg, nil
	}
	if cfg.DownloadDir == "" {
		cfg.DownloadDir = defaultDownloadDir
	}
	// Older builds saved the then-current default tracker list into config.json
	// (and had no trackersVersion field). Merge any newly added defaults once so
	// existing installs benefit from the expanded list without losing trackers
	// the user added themselves.
	migrated := false
	if !hasJSONKey(data, "trackersVersion") {
		cfg.TrackersVersion = 0
	}
	if cfg.TrackersVersion < trackersVersion {
		cfg.Trackers = mergeDefaults(cfg.Trackers)
		cfg.TrackersVersion = trackersVersion
		migrated = true
	}
	// Older builds defaulted to seeding with ratio 1.0 after a download
	// finished. Switch existing installs that still carry that untouched
	// default to "stop when complete"; custom limits are preserved.
	if !hasJSONKey(data, "seedingVersion") {
		cfg.SeedingVersion = 0
	}
	if cfg.SeedingVersion < seedingVersion {
		if cfg.SeedRatioLimit == 1.0 {
			cfg.SeedRatioLimit = 0
		}
		cfg.SeedingVersion = seedingVersion
		migrated = true
	}
	cfg.Normalize()
	if migrated {
		_ = Save(path, cfg)
	}
	return cfg, nil
}

// hasJSONKey reports whether the top-level JSON object contains key.
func hasJSONKey(data []byte, key string) bool {
	var m map[string]json.RawMessage
	if err := json.Unmarshal(data, &m); err != nil {
		return false
	}
	_, ok := m[key]
	return ok
}

// mergeDefaults appends any DefaultTrackers entries missing from list.
func mergeDefaults(list []string) []string {
	seen := make(map[string]struct{}, len(list)+len(DefaultTrackers))
	out := make([]string, 0, len(list)+len(DefaultTrackers))
	for _, tr := range list {
		if tr == "" {
			continue
		}
		if _, ok := seen[tr]; ok {
			continue
		}
		seen[tr] = struct{}{}
		out = append(out, tr)
	}
	for _, tr := range DefaultTrackers {
		if _, ok := seen[tr]; ok {
			continue
		}
		seen[tr] = struct{}{}
		out = append(out, tr)
	}
	return out
}

// Save atomically writes the config as pretty JSON.
func Save(path string, cfg Config) error {
	cfg.Normalize()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	data, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
