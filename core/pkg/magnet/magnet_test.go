package magnet

import (
	"encoding/base32"
	"encoding/hex"
	"errors"
	"strings"
	"testing"
)

const sampleHex = "0123456789abcdef0123456789abcdef01234567"

func sampleBase32(t *testing.T) string {
	t.Helper()
	raw, err := hex.DecodeString(sampleHex)
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimRight(base32.StdEncoding.EncodeToString(raw), "=")
}

func TestParseHexMagnet(t *testing.T) {
	uri := "magnet:?xt=urn:btih:" + strings.ToUpper(sampleHex) +
		"&dn=My%20File&tr=udp%3A%2F%2Ftracker.example%3A1337%2Fannounce&tr=udp%3A%2F%2Ftracker.example%3A1337%2Fannounce&ws=https%3A%2F%2Fmirror.example%2Ffile&xl=12345"
	info, err := Parse(uri)
	if err != nil {
		t.Fatalf("Parse returned error: %v", err)
	}
	if info.InfoHash != sampleHex {
		t.Fatalf("info hash = %q, want %q", info.InfoHash, sampleHex)
	}
	if info.DisplayName != "My File" {
		t.Fatalf("display name = %q", info.DisplayName)
	}
	if len(info.Trackers) != 1 || info.Trackers[0] != "udp://tracker.example:1337/announce" {
		t.Fatalf("trackers = %v", info.Trackers)
	}
	if len(info.WebSeeds) != 1 {
		t.Fatalf("web seeds = %v", info.WebSeeds)
	}
	if info.Length != 12345 {
		t.Fatalf("length = %d", info.Length)
	}
}

func TestParseBase32Magnet(t *testing.T) {
	b32 := sampleBase32(t)
	if len(b32) != 32 {
		t.Fatalf("expected 32-char base32 hash, got %d", len(b32))
	}
	info, err := Parse("magnet:?xt=urn:btih:" + b32)
	if err != nil {
		t.Fatalf("Parse returned error: %v", err)
	}
	if info.InfoHash != sampleHex {
		t.Fatalf("info hash = %q, want %q", info.InfoHash, sampleHex)
	}
}

func TestParseErrors(t *testing.T) {
	cases := []struct {
		name string
		in   string
		code ErrorCode
	}{
		{"empty", "   ", CodeEmptyInput},
		{"wrong scheme", "http://example.com/abc", CodeInvalidScheme},
		{"no xt", "magnet:?dn=onlyname", CodeMissingXT},
		{"short hash", "magnet:?xt=urn:btih:1234", CodeInvalidHash},
		{"bad hex", "magnet:?xt=urn:btih:" + strings.Repeat("z", 40), CodeInvalidHash},
		{"v2 only", "magnet:?xt=urn:btmh:1220" + strings.Repeat("a", 64), CodeUnsupportedHash},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			_, err := Parse(tc.in)
			var pe *ParseError
			if !errors.As(err, &pe) {
				t.Fatalf("expected ParseError, got %v", err)
			}
			if pe.Code != tc.code {
				t.Fatalf("code = %q, want %q", pe.Code, tc.code)
			}
		})
	}
}

func TestExtractFromText(t *testing.T) {
	text := "看看这个资源 magnet:?xt=urn:btih:" + sampleHex + "&dn=demo 提取码: 1234"
	info, err := ExtractFromText(text)
	if err != nil {
		t.Fatalf("ExtractFromText error: %v", err)
	}
	if info.InfoHash != sampleHex || info.DisplayName != "demo" {
		t.Fatalf("unexpected info: %+v", info)
	}
	if _, err := ExtractFromText("no link here"); err == nil {
		t.Fatal("expected error for text without magnet")
	}
}

func TestCanonicalRoundTrip(t *testing.T) {
	orig := "magnet:?xt=urn:btih:" + sampleHex + "&dn=hello%20world&tr=udp%3A%2F%2Ft.example%3A80%2Fa"
	info, err := Parse(orig)
	if err != nil {
		t.Fatal(err)
	}
	again, err := Parse(info.Canonical())
	if err != nil {
		t.Fatalf("canonical reparse failed: %v", err)
	}
	if again.InfoHash != info.InfoHash || again.DisplayName != info.DisplayName || len(again.Trackers) != 1 {
		t.Fatalf("round trip mismatch: %+v vs %+v", again, info)
	}
}

func TestExtractFromTextStopsAtPunctuation(t *testing.T) {
	for _, text := range []string{
		"看看这个 magnet:?xt=urn:btih:" + sampleHex + "&dn=demo）\n快下",
		"(" + "magnet:?xt=urn:btih:" + sampleHex + "&dn=demo)",
		"magnet:?xt=urn:btih:" + sampleHex + "。",
	} {
		info, err := ExtractFromText(text)
		if err != nil {
			t.Fatalf("ExtractFromText(%q) error: %v", text, err)
		}
		if info.InfoHash != sampleHex {
			t.Fatalf("ExtractFromText(%q) hash = %q", text, info.InfoHash)
		}
	}
}
