package main

import (
	"mime"
	"os"
	"path/filepath"
	"testing"
)

func TestDesktopIconHints(t *testing.T) {
	// Avoid relying on the CI image's installed MIME packages.
	if err := mime.AddExtensionType(".kosdeck", "application/vnd.ms-powerpoint"); err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	for _, name := range []string{"slides.KOSDECK", "notes.pdf", "unknown.kosunknown"} {
		if err := os.WriteFile(filepath.Join(dir, name), nil, 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Mkdir(filepath.Join(dir, "target"), 0700); err != nil {
		t.Fatal(err)
	}
	for name, target := range map[string]string{"alias.png": "target", "broken": "missing", "loop": "loop"} {
		if err := os.Symlink(target, filepath.Join(dir, name)); err != nil {
			t.Fatal(err)
		}
	}
	desktop, err := readDesktop(dir)
	if err != nil {
		t.Fatal(err)
	}
	want := map[string][2]string{
		"slides.KOSDECK":     {"file", "application/vnd.ms-powerpoint"},
		"notes.pdf":          {"pdf", ""},
		"unknown.kosunknown": {"file", ""},
		"target":             {"folder", ""},
		"alias.png":          {"file", "inode/directory"},
		"broken":             {"file", ""},
		"loop":               {"file", ""},
	}
	for _, entry := range desktop.Entries {
		if got := [2]string{entry.Kind, entry.MimeType}; got != want[entry.Name] {
			t.Errorf("%s: got %v, want %v", entry.Name, got, want[entry.Name])
		}
		if entry.Name == "alias.png" {
			link, err := os.Lstat(filepath.Join(dir, entry.Name))
			if err != nil || entry.fileID != desktopFileID(link) {
				t.Errorf("lost link identity: %v", err)
			}
		}
		delete(want, entry.Name)
	}
	if len(want) != 0 {
		t.Fatalf("missing entries: %v", want)
	}
}
