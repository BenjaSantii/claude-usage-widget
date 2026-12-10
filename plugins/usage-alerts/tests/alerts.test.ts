import { expect, mock, test } from 'claude-code/testing'
import type { SessionMeasureInput } from 'claude-code'

const NOW = Date.parse('2026-10-01T20:00:00Z')
const RESET = '2026-10-01T22:00:00Z'

function measure(fiveHour: number, resetsAt = RESET): SessionMeasureInput {
  return {
    context: { window: 1_000_000 },
    rateLimits: [
      { kind: 'five_hour', percentUsed: fiveHour, resetsAt },
      { kind: 'seven_day', percentUsed: 10, resetsAt: '2026-10-07T00:00:00Z' },
    ],
    changed: ['rateLimits'],
  }
}

test('notifies once per threshold, again after the window resets', async ($, on) => {
  mock.clock(on, { now: NOW })
  mock.store(on)
  mock.env(on, { HOME: '/Users/me' })
  const notified: string[][] = []
  on('process.run', (_$, e) => {
    if (e.argv[0]?.endsWith('terminal-notifier')) notified.push([...e.argv])
    return { value: { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  const title = (i: number) => notified[i]?.[notified[i].indexOf('-title') + 1]
  on('ui.toast', () => ({ value: undefined }))
  on('session.measure', (_$, e) => ({ changed: e.changed }))

  await $.session.measure(measure(30))
  expect(notified.length).toBe(0)

  await $.session.measure(measure(52))
  await $.session.measure(measure(55))
  expect(notified.length).toBe(1)
  expect(title(0)).toBe('⚠️ Límite 5h ≥ 50%')

  await $.session.measure(measure(97))
  expect(notified.length).toBe(2)
  expect(title(1)).toBe('⚠️ Límite 5h ≥ 95%')

  // New window (different resetsAt): alerts start over.
  await $.session.measure(measure(60, '2026-10-02T03:00:00Z'))
  expect(notified.length).toBe(3)
})

test('saves the latest limits per profile', async ($, on) => {
  mock.clock(on, { now: NOW })
  mock.store(on)
  mock.env(on, { HOME: '/Users/me', CLAUDE_CONFIG_DIR: '/Users/me/.claude-dev-5' })
  const writes: string[][] = []
  on('process.run', (_$, e) => {
    if (e.argv[0] === '/bin/sh') writes.push([...e.argv])
    return { value: { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('ui.toast', () => ({ value: undefined }))
  on('session.measure', (_$, e) => ({ changed: e.changed }))

  await $.session.measure(measure(30))
  expect(writes.length).toBe(1)
  expect(writes[0]?.[4]).toBe('/Users/me/Library/Caches/agent-kit')
  expect(writes[0]?.[6]).toBe('claude-dev-5')
  expect(JSON.parse(writes[0]?.[5] ?? '{}').rateLimits[0].percentUsed).toBe(30)
})
