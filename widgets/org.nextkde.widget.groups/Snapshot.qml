import QtQml

// Gallery preview sample: a plain, serializable desktop snapshot. The live
// instance receives the same shape through host.desktop, so the grouped view
// can draw both from one Widget.qml.
QtObject {
    function getSnapshot(size) {
        return {
            status: "ready",
            output: "preview",
            showExtensions: true,
            iconSize: 56,
            selectedCategory: "shortcuts",
            folderCustomizations: {
                "/home/user/Desktop/Projects": { color: "#4DABF7", emoji: "⭐" }
            },
            entries: [
                { path: "/home/user/Desktop/Firefox.desktop", name: "firefox.desktop",
                    title: "Firefox", kind: "launcher", icon: "firefox" },
                { path: "/home/user/Desktop/Code.desktop", name: "code.desktop",
                    title: "Visual Studio Code", kind: "launcher", icon: "vscode" },
                { path: "/home/user/Desktop/Terminal.desktop", name: "terminal.desktop",
                    title: "Terminal", kind: "launcher", icon: "utilities-terminal" },
                { path: "/home/user/Desktop/Files.desktop", name: "files.desktop",
                    title: "Files", kind: "launcher", icon: "system-file-manager" },
                { path: "/home/user/Desktop/WeChat.desktop", name: "wechat.desktop",
                    title: "WeChat", kind: "launcher", icon: "wechat" },
                { path: "/home/user/Desktop/Photos.desktop", name: "photos.desktop",
                    title: "Photos", kind: "launcher", icon: "applications-graphics" },
                { path: "/home/user/Desktop/wallpaper.png", name: "wallpaper.png",
                    kind: "image", mimeType: "image/png" },
                { path: "/home/user/Desktop/screenshot.jpg", name: "screenshot.jpg",
                    kind: "image", mimeType: "image/jpeg" },
                { path: "/home/user/Desktop/Projects", name: "Projects", kind: "folder",
                    mimeType: "inode/directory" },
                { path: "/home/user/Desktop/Documents", name: "Documents", kind: "folder",
                    mimeType: "inode/directory" },
                { path: "/home/user/Desktop/notes.txt", name: "notes.txt", kind: "text",
                    mimeType: "text/plain" },
                { path: "/home/user/Desktop/report.pdf", name: "report.pdf", kind: "pdf",
                    mimeType: "application/pdf" }
            ]
        }
    }
}
