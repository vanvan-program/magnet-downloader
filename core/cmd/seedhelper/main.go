// Command seedhelper is a tiny local seeder used by the Windows end-to-end
// test. It turns a payload file into a single-file torrent, seeds it, and
// prints one JSON line describing a magnet link that includes the seeder as an
// x.pe peer hint (BEP 9), so the app can connect without DHT or a tracker.
//
//	go run ./cmd/seedhelper -file <path>
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"time"

	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"

	"github.com/vanvan-program/magnet-downloader/core/pkg/config"
	"github.com/vanvan-program/magnet-downloader/core/pkg/engine"
)

type output struct {
	InfoHash    string `json:"infoHash"`
	Magnet      string `json:"magnet"`
	TorrentPath string `json:"torrentPath"`
	Port        int    `json:"port"`
	Name        string `json:"name"`
	Size        int64  `json:"size"`
	SaveDir     string `json:"saveDir"`
}

func main() {
	file := flag.String("file", "", "payload file to seed (single-file torrent)")
	flag.Parse()
	if *file == "" {
		fmt.Fprintln(os.Stderr, "usage: seedhelper -file <path>")
		os.Exit(2)
	}
	abs, err := filepath.Abs(*file)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	info := metainfo.Info{PieceLength: 32 * 1024}
	if err := info.BuildFromFilePath(abs); err != nil {
		fmt.Fprintln(os.Stderr, "build torrent:", err)
		os.Exit(1)
	}
	infoBytes, err := bencode.Marshal(info)
	if err != nil {
		fmt.Fprintln(os.Stderr, "marshal info:", err)
		os.Exit(1)
	}
	mi := metainfo.MetaInfo{InfoBytes: infoBytes}
	ih := mi.HashInfoBytes().HexString()
	name := filepath.Base(abs)
	seedDir := filepath.Dir(abs)

	cfg := config.Default(seedDir)
	cfg.EnableDHT = false
	cfg.EnableUPnP = false
	cfg.Trackers = []string{}
	cfg.SeedRatioLimit = 0

	eng, err := engine.Open(cfg, filepath.Join(os.TempDir(), "yukidl-seedhelper-"+ih[:8]))
	if err != nil {
		fmt.Fprintln(os.Stderr, "open engine:", err)
		os.Exit(1)
	}
	tor, err := eng.Add(engine.AddParams{
		InfoHash:    ih,
		DisplayName: name,
		SavePath:    seedDir,
		InfoBytes:   infoBytes,
	})
	if err != nil {
		fmt.Fprintln(os.Stderr, "add torrent:", err)
		os.Exit(1)
	}
	eng.StartDownload(tor)

	deadline := time.Now().Add(20 * time.Second)
	for tor.Length() == 0 || tor.BytesCompleted() < tor.Length() {
		if time.Now().After(deadline) {
			fmt.Fprintln(os.Stderr, "seeder verification timed out")
			os.Exit(1)
		}
		time.Sleep(100 * time.Millisecond)
	}

	port := eng.Port()
	magnet := fmt.Sprintf("magnet:?xt=urn:btih:%s&dn=%s&x.pe=127.0.0.1:%d",
		ih, url.QueryEscape(name), port)

	// Also dump a real .torrent file so the E2E test can exercise the
	// "open torrent file" path.
	torrentPath := filepath.Join(os.TempDir(), "yukidl-seedhelper-"+ih[:8]+".torrent")
	if tf, err := os.Create(torrentPath); err == nil {
		if err := mi.Write(tf); err != nil {
			fmt.Fprintln(os.Stderr, "write torrent:", err)
		}
		_ = tf.Close()
	}

	out := output{
		InfoHash:    ih,
		Magnet:      magnet,
		TorrentPath: torrentPath,
		Port:        port,
		Name:        name,
		Size:        tor.Length(),
		SaveDir:     seedDir,
	}
	b, _ := json.Marshal(out)
	fmt.Println(string(b))
	_ = os.Stdout.Sync()

	select {} // keep seeding until the test kills the process
}
