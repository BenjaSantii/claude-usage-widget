#!/bin/bash
set -euo pipefail

src="$(cd "$(dirname "$0")" && pwd)"
app="$HOME/Applications/ClaudeUsage.app"
agent="$HOME/Library/LaunchAgents/local.claude-usage-bar.plist"
label="local.claude-usage-bar"
config="$HOME/.config/claude-usage/config.json"

for tool in xcodegen jq; do
  command -v "$tool" >/dev/null || { echo "Falta $tool: brew install $tool"; exit 1; }
done

if [ ! -f "$config" ]; then
  mkdir -p "$(dirname "$config")"
  cp "$src/config.example.json" "$config"
  echo "Creé $config. Pon tu Team ID y tus cuentas, y vuelve a correr ./install.sh"
  exit 1
fi

team=$(jq -r '.teamId // empty' "$config")
if [ -z "$team" ] || [ "$team" = "TU_TEAM_ID" ]; then
  echo "Falta teamId en $config. Tus equipos en Xcode:"
  defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null | grep -E "teamID|teamName" | sed 's/^ */  /'
  exit 1
fi

if command -v claude >/dev/null; then
  for profile in $(jq -r '.accounts[].profile' "$config"); do
    if [ "$profile" = "claude" ]; then env_args=(-u CLAUDE_CONFIG_DIR); dir="$HOME/.claude"
    else env_args=("CLAUDE_CONFIG_DIR=$HOME/.$profile"); dir="$HOME/.$profile"; fi
    if jq -e '.enabledPlugins // {} | keys | any(startswith("usage-alerts@"))' "$dir/settings.json" >/dev/null 2>&1; then
      continue
    fi
    echo "Instalando usage-alerts en $dir"
    env "${env_args[@]}" claude plugin marketplace add "$src" >/dev/null
    env "${env_args[@]}" claude plugin install usage-alerts@claude-usage-widget --scope user >/dev/null
  done
else
  echo "Aviso: no encontré la CLI claude, así que no instalé usage-alerts"
fi

cd "$src"
xcodegen generate --quiet
xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$team" BUNDLE_ID_PREFIX="com.$(tr '[:upper:]' '[:lower:]' <<<"$team")" -quiet build

launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
rm -rf "$app" "$HOME/Applications/ClaudeUsageBar.app"
mkdir -p "$HOME/Applications" "$(dirname "$agent")"
cp -R build/Build/Products/Release/ClaudeUsage.app "$app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"

cat > "$agent" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array><string>$app/Contents/MacOS/ClaudeUsage</string></array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$(id -u)" "$agent"
echo "Instalada en $app y se abre al iniciar sesión"
