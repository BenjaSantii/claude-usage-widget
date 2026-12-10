#!/bin/bash
# Saves each Claude profile's current limits, including usage from other machines.
# It first reads the usage endpoint with the profile's CLI login token, which sends
# no message. If that login is missing or expired, it sends a minimal Haiku request
# so the usage-alerts mod saves the limits instead.
# Usage: claude-usage-refresh.sh [--if-older SECONDS] PROFILE...
# PROFILE "claude" is ~/.claude; any other name is ~/.<name>.
# A token from `claude setup-token`, saved in the Keychain as service
# "claude-usage-<profile>", is used when present because CLI logins expire.

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
cache="$HOME/Library/Caches/agent-kit"
lock="$cache/usage-refresh.lock"
stamp="$cache/usage-refresh.last"
mkdir -p "$cache"

if [ "$1" = "--if-older" ]; then
  max_age=$2
  shift 2
  if [ -f "$stamp" ] && [ $(( $(date +%s) - $(stat -f %m "$stamp") )) -lt "$max_age" ]; then
    exit 0
  fi
fi

if [ -d "$lock" ] && [ $(( $(date +%s) - $(stat -f %m "$lock") )) -gt 300 ]; then
  rmdir "$lock"
fi
mkdir "$lock" 2>/dev/null || exit 0
trap 'rmdir "$lock"' EXIT
touch "$stamp"

read_usage_endpoint() {
  local profile=$1 service="Claude Code-credentials" creds token expires body
  [ "$profile" != "claude" ] && service="$service-$(printf '%s' "$HOME/.$profile" | shasum -a 256 | cut -c1-8)"
  creds=$(security find-generic-password -s "$service" -w 2>/dev/null) || return 1
  token=$(jq -r '.claudeAiOauth.accessToken // empty' <<<"$creds")
  expires=$(jq -r '.claudeAiOauth.expiresAt // 0' <<<"$creds")
  [ -n "$token" ] && [ "$expires" -gt $(( ($(date +%s) + 60) * 1000 )) ] || return 1
  body=$(curl -sf -m 15 https://api.anthropic.com/api/oauth/usage \
    -H "Authorization: Bearer $token" -H "anthropic-beta: oauth-2025-04-20") || return 1
  jq -ce --arg dir "$HOME/.$profile" --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" '
    {configDir: $dir, updatedAt: $now, rateLimits: [
      ("five_hour", "seven_day") as $kind | select(.[$kind] != null)
      | {kind: $kind, percentUsed: .[$kind].utilization, resetsAt: (.[$kind].resets_at[0:19] + "Z")}
    ]}' <<<"$body" > "$cache/rate-limits-$profile.json.tmp" || return 1
  mv "$cache/rate-limits-$profile.json.tmp" "$cache/rate-limits-$profile.json"
}

probe() {
  local profile=$1 token output
  if read_usage_endpoint "$profile"; then
    rm -f "$cache/usage-refresh-error-$profile.txt"
    return
  fi
  local error_file="$cache/usage-refresh-error-$profile.txt"
  token=$(security find-generic-password -s "claude-usage-$profile" -w 2>/dev/null)
  local -a env_args=(-u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_OAUTH_TOKEN)
  [ "$profile" != "claude" ] && env_args+=("CLAUDE_CONFIG_DIR=$HOME/.$profile")
  [ -n "$token" ] && env_args+=("CLAUDE_CODE_OAUTH_TOKEN=$token")
  if output=$(cd /tmp && env "${env_args[@]}" claude -p "Responde solo: ok" \
    --model haiku --tools "" --no-session-persistence \
    --settings '{"enabledPlugins":{"done-notify@agent-kit":false}}' 2>&1); then
    rm -f "$error_file"
  else
    printf '%s' "$output" | tail -n 1 > "$error_file"
  fi
}

for profile in "$@"; do
  probe "$profile" &
done
wait
