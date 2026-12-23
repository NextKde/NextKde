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

func TestDesktopLauncherNameFollowsLocale(t *testing.T) {
	path := filepath.Join(t.TempDir(), "files.desktop")
	entry := "[Desktop Entry]\nType=Application\nName=Files\nName[zh_CN]=文件\nName[pt] = Arquivos\n" +
		"Name[sr@latin]=Datoteke\nIcon=files\n\n[Desktop Action new]\nName=New Window\nName[zh_CN]=新建窗口\nName[fr]=Nouvelle\n"
	if err := os.WriteFile(path, []byte(entry), 0600); err != nil {
		t.Fatal(err)
	}
	for _, test := range []struct{ language, lcAll, lcMessages, lang, want string }{
		{want: "Files"},
		{lang: "zh_CN.UTF-8", want: "文件"},
		{lang: "pt_BR.UTF-8", want: "Arquivos"},
		{lang: "sr_RS.UTF-8@latin", want: "Datoteke"},
		{lang: "zh_TW.UTF-8", want: "Files"},
		// Only the main group names the launcher.
		{lang: "fr_FR.UTF-8", want: "Files"},
		{lcMessages: "zh_CN.UTF-8", lang: "pt_BR.UTF-8", want: "文件"},
		{lcAll: "pt_BR.UTF-8", lcMessages: "zh_CN.UTF-8", want: "Arquivos"},
		// Plasma keeps the language here and the regional formats in LANG.
		{language: "zh_CN:en_US", lang: "en_US.UTF-8", want: "文件"},
		{language: "fr:pt_BR", lang: "zh_CN.UTF-8", want: "Arquivos"},
		// The plain Name is the English one, so English must not fall through.
		{language: "en_US:zh_CN", lang: "zh_CN.UTF-8", want: "Files"},
		{language: "zh_CN", lang: "C", want: "Files"},
	} {
		t.Setenv("LANGUAGE", test.language)
		t.Setenv("LC_ALL", test.lcAll)
		t.Setenv("LC_MESSAGES", test.lcMessages)
		t.Setenv("LANG", test.lang)
		if name, icon := desktopLauncherPresentation(path); name != test.want || icon != "files" {
			t.Errorf("%+v: got %q with icon %q", test, name, icon)
		}
	}
}
