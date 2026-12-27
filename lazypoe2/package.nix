# LazyPoe2 for NixOS: https://github.com/andyanthoine/LazyPoe2 with the Linux port.
{
  lib,
  rustPlatform,
  cargo-tauri,
  nodejs_22,
  importNpmLock,
  pkg-config,
  wrapGAppsHook3,
  makeDesktopItem,
  copyDesktopItems,
  webkitgtk_4_1,
  gtk3,
  gtk-layer-shell,
  libsoup_3,
  libayatana-appindicator,
  librsvg,
  glib-networking,
  openssl,
  xdotool,
  tesseract,
  kdePackages,

  src,
  patches ? [ ],
  version ? (lib.importJSON "${src}/package.json").version,
}:

let
  # What the screen read (Alt + B) uses; the game texts it knows are English and French.
  tesseract' = tesseract.override { enableLanguages = [ "eng" "fra" "spa" ]; };
in
rustPlatform.buildRustPackage {
  pname = "lazypoe2";
  inherit version src patches;

  # Both from the lock files: no hash to change with a new version.
  npmDeps = importNpmLock { npmRoot = src; };
  cargoRoot = "src-tauri";
  buildAndTestSubdir = "src-tauri";
  cargoLock.lockFile = ./Cargo.lock;

  nativeBuildInputs = [
    cargo-tauri
    nodejs_22
    importNpmLock.npmConfigHook
    pkg-config
    wrapGAppsHook3
    copyDesktopItems
  ];

  buildInputs = [
    webkitgtk_4_1
    gtk3
    gtk-layer-shell
    libsoup_3
    libayatana-appindicator
    librsvg
    glib-networking # HTTPS in the web views (item pictures)
    openssl
    xdotool
  ];

  # The port's own dependencies, then the libraries opened by name at run time.
  postPatch = ''
    cp ${./Cargo.lock} src-tauri/Cargo.lock
    substituteInPlace src-tauri/src/linux/layer.rs \
      --replace-fail '"libgtk-layer-shell.so.0"' '"${gtk-layer-shell}/lib/libgtk-layer-shell.so.0"'
    substituteInPlace src-tauri/src/main.rs \
      --replace-fail 'c"libwebkit2gtk-4.1.so.0"' 'c"${webkitgtk_4_1}/lib/libwebkit2gtk-4.1.so.0"'
    substituteInPlace $cargoDepsCopy/libappindicator-sys-*/src/lib.rs \
      --replace-fail "libayatana-appindicator3.so.1" "${libayatana-appindicator}/lib/libayatana-appindicator3.so.1"
  '';

  buildPhase = ''
    runHook preBuild
    # --no-bundle: Nix installs the files; no updater archive either (it needs the author's key).
    cargo tauri build --no-bundle -- --offline
    runHook postBuild
  '';

  checkPhase = ''
    runHook preCheck
    npm test
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 src-tauri/target/release/lazy-poe2 $out/bin/lazypoe2
    for size in 32 64 128; do
      install -Dm644 src-tauri/icons/''${size}x''${size}.png \
        $out/share/icons/hicolor/''${size}x''${size}/apps/lazypoe2.png
    done
    install -Dm644 src-tauri/icons/icon.png $out/share/icons/hicolor/512x512/apps/lazypoe2.png
    runHook postInstall
  '';

  # KWin finds this file by the program's path, and lets it take the screen read's captures.
  desktopItems = [
    (makeDesktopItem {
      name = "lazypoe2";
      desktopName = "LazyPoe2";
      comment = "Crafting and price check overlay for Path of Exile 2";
      exec = "@out@/bin/lazypoe2";
      icon = "lazypoe2";
      categories = [ "Game" "Utility" ];
      startupWMClass = "lazypoe2";
      extraConfig."X-KDE-DBUS-Restricted-Interfaces" = "org.kde.KWin.ScreenShot2";
    })
  ];

  preFixup = ''
    substituteInPlace $out/share/applications/lazypoe2.desktop --replace-fail "@out@" "$out"
    gappsWrapperArgs+=(
      --suffix PATH : ${lib.makeBinPath [ tesseract' kdePackages.spectacle ]}
      --set LAZYPOE2_EXEC lazypoe2
    )
  '';

  meta = {
    description = "Crafting and price check overlay for Path of Exile 2";
    homepage = "https://github.com/andyanthoine/LazyPoe2";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
    mainProgram = "lazypoe2";
  };
}
