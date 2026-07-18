{
  lib,
  flake,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  dpkg,
  wrapGAppsHook3,
  copyDesktopItems,
  makeDesktopItem,

  # Directly linked (DT_NEEDED) by the main `github` binary and the bundled
  # shared objects; autoPatchelfHook resolves these from buildInputs and fails
  # the build if any are missing.
  alsa-lib,
  atk,
  cairo,
  gcc-unwrapped,
  gdk-pixbuf,
  glib,
  gtk3,
  harfbuzz,
  libsoup_3,
  libpulseaudio,
  openssl,
  pango,
  webkitgtk_4_1,

  # Wired onto the runtime environment by wrapGAppsHook3: glib-networking
  # provides webkit's TLS GIO module (required for HTTPS/sign-in), librsvg the
  # SVG gdk-pixbuf loader, and gsettings-desktop-schemas the default settings.
  glib-networking,
  gsettings-desktop-schemas,
  librsvg,

  # Loaded at runtime via dlopen; nothing lists these in DT_NEEDED, so they go
  # in runtimeDependencies to land on the RUNPATH regardless. libayatana is the
  # system tray/indicator (a hard Depends of the .deb); libglvnd backs webkit's
  # GL rendering.
  libayatana-appindicator,
  libglvnd,

  # Placed on the wrapped binary's PATH: xdg-utils lets the app open
  # OAuth/external links; nodejs runs the bundled Node-based Copilot SDK and
  # extension helpers (without it the app logs node_available=false and those
  # features are silently disabled). Suffixed so a user's own node wins.
  nodejs,
  xdg-utils,
}:

let
  pname = "copilot-desktop";

  # update.py refreshes version/urls/hashes from the github/app GitHub releases.
  versionData = builtins.fromJSON (builtins.readFile ./hashes.json);
  inherit (versionData) version urls hashes;

  platform = stdenvNoCC.hostPlatform.system;

  # Upstream productName; Tauri resolves the resource directory as
  # <exe_dir>/../lib/<productName>, so the installed binary must sit in a `bin`
  # dir whose sibling `lib` holds this folder.
  productDir = "GitHub Copilot";
in
stdenvNoCC.mkDerivation {
  inherit pname version;

  src = fetchurl {
    url = urls.${platform} or (throw "Unsupported system: ${platform}");
    hash = hashes.${platform} or (throw "Unsupported system: ${platform}");
  };

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    wrapGAppsHook3
    copyDesktopItems
  ];

  buildInputs = [
    alsa-lib
    atk
    cairo
    gcc-unwrapped.lib
    gdk-pixbuf
    glib
    glib-networking
    gsettings-desktop-schemas
    gtk3
    harfbuzz
    librsvg
    libpulseaudio
    libsoup_3
    openssl
    pango
    webkitgtk_4_1
  ];

  # dlopen()ed at runtime, so autoPatchelfHook cannot discover them from
  # DT_NEEDED; list them here to force them onto every payload's RUNPATH.
  runtimeDependencies = [
    libayatana-appindicator
    libglvnd
  ];

  # We create the launcher wrapper ourselves in preFixup (the real binary lives
  # under libexec, not $out/bin), so let wrapGAppsHook3 only assemble the GTK/GIO
  # environment via gappsWrapperArgs.
  dontWrapGApps = true;

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb -x $src .
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/libexec/${pname}/bin" "$out/libexec/${pname}/lib" "$out/bin" "$out/share"

    # Preserve the upstream usr/{bin,lib} layout so Tauri's relative resource
    # resolution (<exe_dir>/../lib/${productDir}) keeps working, and so the
    # bundled onnxruntime/Foundry/pulse plugins resolve next to it.
    cp -a "usr/lib/${productDir}" "$out/libexec/${pname}/lib/${productDir}"
    cp -a usr/bin/github "$out/libexec/${pname}/bin/github"
    cp -a usr/bin/git-credential-copilot "$out/libexec/${pname}/bin/git-credential-copilot"

    cp -a usr/share/icons "$out/share/icons"
    # The shipped icons are named `github`; rename to match the desktop entry.
    find "$out/share/icons" -type f -name 'github.png' | while read -r icon; do
      mv "$icon" "$(dirname "$icon")/${pname}.png"
    done

    # git looks up credential helpers as git-credential-<name> on PATH.
    ln -s "$out/libexec/${pname}/bin/git-credential-copilot" \
      "$out/bin/git-credential-copilot"

    runHook postInstall
  '';

  # gappsWrapperArgs is populated by wrapGAppsHook3's own preFixup hook, which
  # runs before this string, so the GTK/GIO env is available here.
  preFixup = ''
    makeWrapper "$out/libexec/${pname}/bin/github" "$out/bin/${pname}" \
      "''${gappsWrapperArgs[@]}" \
      --set-default WEBKIT_DISABLE_DMABUF_RENDERER 1 \
      --prefix LD_LIBRARY_PATH : "$out/libexec/${pname}/lib/${productDir}:$out/libexec/${pname}/lib/${productDir}/native-plugins" \
      --suffix PATH : "${
        lib.makeBinPath [
          nodejs
          xdg-utils
        ]
      }"
  '';

  desktopItems = [
    (makeDesktopItem {
      name = pname;
      desktopName = "GitHub Copilot";
      genericName = "AI Coding Agent";
      comment = "Agent-native desktop app for GitHub Copilot";
      exec = "${pname} %u";
      icon = pname;
      startupNotify = true;
      # Matches the WM class the Tauri app sets for itself (upstream .desktop).
      startupWMClass = "github";
      categories = [
        "Development"
        "Utility"
      ];
      keywords = [
        "AI"
        "Copilot"
        "GitHub"
        "Agent"
        "Assistant"
      ];
      # OAuth sign-in / deep-link handlers registered by upstream.
      mimeTypes = [
        "x-scheme-handler/github-app"
        "x-scheme-handler/ghapp"
        "x-scheme-handler/gh"
      ];
    })
  ];

  passthru.category = "AI Coding Agents";

  meta = with lib; {
    description = "Agent-native desktop app for GitHub Copilot";
    homepage = "https://github.com/github/app";
    changelog = "https://github.com/github/app/releases/tag/v${version}";
    license = flake.lib.licenses.unfree;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
    maintainers = with flake.lib.maintainers; [ ADobin ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = pname;
  };
}
