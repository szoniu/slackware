// Written by the Slackware installer: a plain colour as the default wallpaper.
// Plasma runs this once per account, right after it has made the first desktop.
// A desktop with a picture or a plugin somebody chose is left alone.
for (const desktop of desktops()) {
    desktop.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    if (desktop.wallpaperPlugin === "org.kde.image" && !desktop.readConfig("Image", "")) {
        desktop.wallpaperPlugin = "org.kde.color";
        desktop.currentConfigGroup = ["Wallpaper", "org.kde.color", "General"];
        desktop.writeConfig("Color", "@COLOR@");
    }
}
