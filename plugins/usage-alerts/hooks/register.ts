import type { EngineInterface, Register, SessionRateLimit } from 'claude-code'

// Thresholds (percent used) that raise an alert, per rate-limit window.
export const THRESHOLDS: Record<string, number[]> = {
  five_hour: [50, 80, 95],
  seven_day: [80, 95],
}

const LABELS: Record<string, string> = { five_hour: '5h', seven_day: '7d' }

// The highest threshold the window has crossed, or undefined.
export function crossed(limit: SessionRateLimit): number | undefined {
  const steps = THRESHOLDS[limit.kind] ?? []
  return steps.filter(t => limit.percentUsed >= t).at(-1)
}

function resetIn(resetsAt: string | undefined, now: number): string {
  if (!resetsAt) return ''
  const mins = Math.max(0, Math.round((Date.parse(resetsAt) - now) / 60000))
  const h = Math.floor(mins / 60)
  const m = mins % 60
  return h >= 24 ? ` · reinicia en ${Math.floor(h / 24)}d${h % 24}h` : ` · reinicia en ${h}h${m}m`
}

const CLAUDE_ICNS = '/Applications/Claude.app/Contents/Resources/electron.icns'
const NOTIFIERS = ['/opt/homebrew/bin/terminal-notifier', '/usr/local/bin/terminal-notifier']

export type Notice = { title: string; subtitle?: string; body: string }

async function run($: EngineInterface, argv: string[]): Promise<boolean> {
  try {
    return (await $.process.run(argv)).exitCode === 0
  } catch {
    return false // the command does not exist or could not start
  }
}

// Claude's app icon as a PNG, extracted once from Claude.app into the user's cache
// (never shipped in this repo). Undefined when Claude.app is not installed.
let icon: Promise<string | undefined> | undefined
function claudeIcon($: EngineInterface): Promise<string | undefined> {
  icon ??= (async () => {
    const dir = `${(await $.env.get('HOME')) ?? '/tmp'}/Library/Caches/agent-kit`
    const png = `${dir}/claude.png`
    if (await run($, ['test', '-s', png])) return png
    const made =
      (await run($, ['mkdir', '-p', dir])) &&
      (await run($, ['sips', '-s', 'format', 'png', '-Z', '256', CLAUDE_ICNS, '--out', png]))
    return made ? png : undefined
  })()
  return icon
}

// Superset workspace display name, when the session runs inside one.
let workspace: Promise<string | undefined> | undefined
export function supersetWorkspace($: EngineInterface): Promise<string | undefined> {
  workspace ??= (async () => {
    const id = await $.env.get('SUPERSET_WORKSPACE_ID')
    const home = await $.env.get('SUPERSET_HOME_DIR')
    if (!id || !home) return undefined
    try {
      const { exitCode, stdout } = await $.process.run([`${home}/bin/superset`, 'ws', 'get', id, '--local', '--json'])
      if (exitCode !== 0) return undefined
      const name: unknown = JSON.parse(stdout).name
      return typeof name === 'string' && name ? name : undefined
    } catch {
      return undefined
    }
  })()
  return workspace
}

// Native macOS notification, shown whatever app is in front. terminal-notifier (brew)
// adds the subtitle, Claude's icon and click-to-open-Superset; osascript is the fallback.
// Text always travels as argv, never interpolated into a script.
export async function notify($: EngineInterface, n: Notice): Promise<void> {
  const image = await claudeIcon($)
  const inSuperset = (await $.env.get('SUPERSET_WORKSPACE_ID')) !== undefined
  for (const bin of NOTIFIERS) {
    const argv = [bin, '-title', n.title, '-message', n.body, '-sound', 'Glass']
    if (n.subtitle) argv.push('-subtitle', n.subtitle)
    if (image) argv.push('-contentImage', image)
    if (inSuperset) argv.push('-activate', 'com.superset.desktop')
    if (await run($, argv)) return
  }
  await run($, [
    'osascript',
    '-e', 'on run argv',
    '-e', 'display notification (item 3 of argv) with title (item 1 of argv) subtitle (item 2 of argv) sound name "Glass"',
    '-e', 'end run',
    n.title,
    n.subtitle ?? '',
    n.body,
  ])
}

// Last limits seen by this profile's sessions, for tools that cannot read them from the API.
async function saveSnapshot($: EngineInterface, limits: SessionRateLimit[], now: number): Promise<void> {
  const home = (await $.env.get('HOME')) ?? '/tmp'
  const configDir = (await $.env.get('CLAUDE_CONFIG_DIR')) ?? `${home}/.claude`
  const profile = configDir.replace(/\/+$/, '').split('/').pop()?.replace(/^\./, '') || 'claude'
  const dir = `${home}/Library/Caches/agent-kit`
  const json = JSON.stringify({ configDir, updatedAt: new Date(now).toISOString(), rateLimits: limits })
  await run($, ['/bin/sh', '-c', 'mkdir -p "$1" && printf %s "$2" > "$1/rate-limits-$3.json"', 'sh', dir, json, profile])
}

export const register: Register = on => {
  on('session.measure', async ($, e, next) => {
    if (e.changed.includes('rateLimits')) {
      const now = await $.clock.now()
      await saveSnapshot($, e.rateLimits, now)

      // Forget windows that already reset.
      for (const old of await $.store.keys()) {
        const at = Date.parse(old.slice(old.indexOf(':') + 1))
        if (!Number.isNaN(at) && at < now) await $.store.delete(old)
      }

      for (const limit of e.rateLimits) {
        const level = crossed(limit)
        if (level === undefined) continue

        // One alert per threshold per window, shared by every session:
        // the key changes when the window resets.
        const key = `${limit.kind}:${limit.resetsAt ?? 'unknown'}`
        const notified = Number((await $.store.get(key)) ?? 0)
        if (level <= notified) continue
        await $.store.set(key, level)

        const label = LABELS[limit.kind] ?? limit.kind
        const body = `Uso ${label}: ${Math.round(limit.percentUsed)}%${resetIn(limit.resetsAt, now)}`
        $.ui.toast(`⚠ ${body}`)
        await notify($, { title: `⚠️ Límite ${label} ≥ ${level}%`, subtitle: await supersetWorkspace($), body })
      }
    }
    return next(e)
  })
}
