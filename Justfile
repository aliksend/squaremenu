# SquareMenu development commands. List: `just --list`.

app := "build/SquareMenu.app"
# Signing: the "SquareMenu Dev" certificate from the keychain if present (with it, macOS
# permissions such as Accessibility survive rebuilds), otherwise ad-hoc ("-").
# Create the certificate: `just cert`. Another one: `just sign="Certificate name" bundle`.
sign := `security find-certificate -c "SquareMenu Dev" >/dev/null 2>&1 && echo "SquareMenu Dev" || echo "-"`

default:
    @just --list

# Build the debug version
build:
    swift build

# Run the debug version from the terminal (logs are visible right away; Ctrl+C quits)
dev: build
    .build/debug/SquareMenu

# Build release and package into build/SquareMenu.app (swiftflags: e.g. "--arch arm64 --arch x86_64")
bundle swiftflags="":
    swift build -c release {{swiftflags}}
    rm -rf {{app}}
    mkdir -p {{app}}/Contents/MacOS {{app}}/Contents/Resources
    cp "$(swift build -c release {{swiftflags}} --show-bin-path)/SquareMenu" {{app}}/Contents/MacOS/
    cp Resources/Info.plist {{app}}/Contents/
    cp -R Plugins {{app}}/Contents/Resources/plugins
    if ls Resources/menubar.* >/dev/null 2>&1; then cp Resources/menubar.* {{app}}/Contents/Resources/; fi
    codesign --force --sign "{{sign}}" {{app}}
    @echo "Done: {{app}}"

# Universal (arm64 + x86_64) release build with this version, zipped to build/SquareMenu-<version>.zip (used by CI)
release version: (bundle "--arch arm64 --arch x86_64")
    plutil -replace CFBundleShortVersionString -string "{{version}}" {{app}}/Contents/Info.plist
    plutil -replace CFBundleVersion -string "{{version}}" {{app}}/Contents/Info.plist
    codesign --force --sign "{{sign}}" {{app}}
    rm -f build/SquareMenu-{{version}}.zip
    ditto -c -k --keepParent {{app}} build/SquareMenu-{{version}}.zip
    @echo "Done: build/SquareMenu-{{version}}.zip"

# Build the .app and run it (the previous instance is closed)
run: bundle
    -pkill -x SquareMenu
    open {{app}}

# Copy to ~/Applications
install: bundle
    -pkill -x SquareMenu
    mkdir -p ~/Applications
    rm -rf ~/Applications/SquareMenu.app
    cp -R {{app}} ~/Applications/
    open ~/Applications/SquareMenu.app

# Render the menu to PNG (no window). keys: presses separated by spaces, e.g. "7 + 0"
snapshot keys="" out="build/menu.png": build
    mkdir -p "$(dirname {{out}})"
    .build/debug/SquareMenu --snapshot {{out}} --keys "{{keys}}"
    @echo "{{out}}"

# Write the config JSON Schema (core + plugin params) next to the config
schema: build
    .build/debug/SquareMenu --schema

# Open the config in the default editor
config:
    open "$(ls ~/.config/squaremenu/config.json5 ~/.config/squaremenu/config.jsonc ~/.config/squaremenu/config.json 2>/dev/null | head -1)"

# Open the user plugins folder
plugins:
    mkdir -p ~/.config/squaremenu/plugins
    open ~/.config/squaremenu/plugins

# On the first signing macOS asks for key access: choose "Always Allow".
# Create a self-signed "SquareMenu Dev" certificate for signing (once)
cert:
    #!/usr/bin/env bash
    set -euo pipefail
    if security find-certificate -c "SquareMenu Dev" >/dev/null 2>&1; then echo "already exists"; exit 0; fi
    d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
    printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=SquareMenu Dev\n[ext]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$d/cfg"
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout "$d/key.pem" -out "$d/cert.pem" -config "$d/cfg"
    p=$(LC_ALL=C tr -dc A-Za-z0-9 </dev/urandom | head -c 24)
    /usr/bin/openssl pkcs12 -export -inkey "$d/key.pem" -in "$d/cert.pem" -name "SquareMenu Dev" -out "$d/id.p12" -passout "pass:$p"
    security import "$d/id.p12" -k ~/Library/Keychains/login.keychain-db -P "$p" -T /usr/bin/codesign
    echo "Done: certificate SquareMenu Dev"

clean:
    rm -rf .build build
