// Package magnet parses and validates BitTorrent magnet links (BEP 9 / BEP 53).
package magnet

import (
	"encoding/base32"
	"encoding/hex"
	"fmt"
	"net/url"
	"strconv"
	"strings"
)

// ErrorCode is a stable, UI-friendly error identifier.
type ErrorCode string

const (
	CodeEmptyInput      ErrorCode = "EMPTY_INPUT"
	CodeInvalidScheme   ErrorCode = "INVALID_SCHEME"
	CodeMissingXT       ErrorCode = "MISSING_XT"
	CodeInvalidHash     ErrorCode = "INVALID_HASH"
	CodeUnsupportedHash ErrorCode = "UNSUPPORTED_HASH"
	CodeInvalidTorrent  ErrorCode = "INVALID_TORRENT"
	CodeNotFound        ErrorCode = "NOT_FOUND"
)

// ParseError carries a machine-readable code plus a human readable detail.
type ParseError struct {
	Code   ErrorCode `json:"code"`
	Detail string    `json:"detail"`
}

func (e *ParseError) Error() string { return string(e.Code) + ": " + e.Detail }

// Info is the normalized form of a magnet link.
type Info struct {
	InfoHash    string   `json:"infoHash"` // 40-char lowercase hex
	DisplayName string   `json:"displayName,omitempty"`
	Trackers    []string `json:"trackers,omitempty"`
	WebSeeds    []string `json:"webSeeds,omitempty"`
	Peers       []string `json:"peers,omitempty"` // x.pe peer hints ("host:port")
	Length      int64    `json:"length,omitempty"`
	Raw         string   `json:"raw"`
}

// Parse parses a raw magnet URI. Only BitTorrent v1 info hashes (urn:btih) are supported.
func Parse(raw string) (*Info, error) {
	s := strings.TrimSpace(raw)
	if s == "" {
		return nil, &ParseError{Code: CodeEmptyInput, Detail: "magnet link is empty"}
	}
	u, err := url.Parse(s)
	if err != nil || !strings.EqualFold(u.Scheme, "magnet") {
		return nil, &ParseError{Code: CodeInvalidScheme, Detail: "link must start with magnet:?"}
	}
	q, err := url.ParseQuery(u.RawQuery)
	if err != nil {
		return nil, &ParseError{Code: CodeInvalidScheme, Detail: "malformed query string: " + err.Error()}
	}

	var hashHex string
	sawBTMH := false
	for _, xt := range q["xt"] {
		lower := strings.ToLower(strings.TrimSpace(xt))
		switch {
		case strings.HasPrefix(lower, "urn:btih:"):
			h, err := normalizeBTIH(strings.TrimSpace(xt[len("urn:btih:"):]))
			if err != nil {
				return nil, err
			}
			hashHex = h
		case strings.HasPrefix(lower, "urn:btmh:"):
			sawBTMH = true
		}
		if hashHex != "" {
			break
		}
	}
	if hashHex == "" {
		if sawBTMH {
			return nil, &ParseError{Code: CodeUnsupportedHash, Detail: "BitTorrent v2 (btmh) links are not supported yet"}
		}
		return nil, &ParseError{Code: CodeMissingXT, Detail: "missing xt=urn:btih:<hash>"}
	}

	info := &Info{
		InfoHash:    hashHex,
		DisplayName: strings.TrimSpace(q.Get("dn")),
		Trackers:    dedupe(q["tr"]),
		WebSeeds:    dedupe(q["ws"]),
		Peers:       dedupe(q["x.pe"]),
		Raw:         s,
	}
	if xl := q.Get("xl"); xl != "" {
		if n, err := strconv.ParseInt(xl, 10, 64); err == nil && n > 0 {
			info.Length = n
		}
	}
	return info, nil
}

// ExtractFromText finds the first magnet link inside arbitrary text (share sheets, chat messages, ...).
func ExtractFromText(text string) (*Info, error) {
	idx := strings.Index(strings.ToLower(text), "magnet:?")
	if idx < 0 {
		return nil, &ParseError{Code: CodeNotFound, Detail: "no magnet link found in text"}
	}
	rest := text[idx:]
	// A magnet link ends at whitespace, quotes, brackets or common sentence
	// punctuation that chat apps append after a pasted link.
	end := len(rest)
	for i, r := range rest {
		switch r {
		case ' ', '\n', '\r', '\t', '"', '\'', '<', '>', ')', ']', '}', '，', '。', '；', '）', '】', '》':
			end = i
		}
		if end != len(rest) {
			break
		}
	}
	return Parse(rest[:end])
}

// Canonical rebuilds a clean magnet URI from the parsed info.
func (i *Info) Canonical() string {
	var b strings.Builder
	b.WriteString("magnet:?xt=urn:btih:")
	b.WriteString(i.InfoHash)
	if i.DisplayName != "" {
		b.WriteString("&dn=")
		b.WriteString(url.QueryEscape(i.DisplayName))
	}
	for _, tr := range i.Trackers {
		b.WriteString("&tr=")
		b.WriteString(url.QueryEscape(tr))
	}
	for _, ws := range i.WebSeeds {
		b.WriteString("&ws=")
		b.WriteString(url.QueryEscape(ws))
	}
	for _, peer := range i.Peers {
		b.WriteString("&x.pe=")
		b.WriteString(url.QueryEscape(peer))
	}
	return b.String()
}

func normalizeBTIH(h string) (string, error) {
	h = strings.TrimSpace(h)
	switch len(h) {
	case 40:
		raw, err := hex.DecodeString(h)
		if err != nil || len(raw) != 20 {
			return "", &ParseError{Code: CodeInvalidHash, Detail: "info hash is not valid hex"}
		}
		return strings.ToLower(h), nil
	case 32:
		raw, err := base32.StdEncoding.WithPadding(base32.NoPadding).DecodeString(strings.ToUpper(h))
		if err != nil || len(raw) != 20 {
			return "", &ParseError{Code: CodeInvalidHash, Detail: "info hash is not valid base32"}
		}
		return hex.EncodeToString(raw), nil
	default:
		return "", &ParseError{Code: CodeInvalidHash, Detail: fmt.Sprintf("info hash must be 40 hex or 32 base32 chars, got %d", len(h))}
	}
}

func dedupe(items []string) []string {
	seen := make(map[string]struct{}, len(items))
	out := make([]string, 0, len(items))
	for _, it := range items {
		it = strings.TrimSpace(it)
		if it == "" {
			continue
		}
		if _, ok := seen[it]; ok {
			continue
		}
		seen[it] = struct{}{}
		out = append(out, it)
	}
	return out
}
