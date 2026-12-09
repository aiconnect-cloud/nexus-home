import type { EngineInterface, Register } from 'claude-code'

/** The answer of `bin/home day check` that hands this session the day's Morning Brief. */
export const opensBrief = (exitCode: number, stdout: string): boolean => exitCode === 0 && stdout.startsWith('Morning Brief pending')

/** The session's folder when it is a Nexus Home with the day command; elsewhere the mod stays quiet. */
async function homeOf($: EngineInterface): Promise<string | undefined> {
  const root = await $.session.root()
  const isHome = (await $.fs.exists(`${root}/nexus-home.json`)) && (await $.fs.exists(`${root}/commands/day/run`))

  return isHome ? root : undefined
}

// The home's hook already tells the agent, but the agent only speaks after the person's first message.
// The mod asks the same check as mod-<session>: the day's first session gets it once, and the mod sends the prompt itself.
async function morningBrief($: EngineInterface): Promise<void> {
  if ((await $.session.turns()) > 0) return
  const root = await homeOf($)
  if (!root) return
  const r = await $.process.run([`${root}/bin/home`, 'day', 'check'], {
    cwd: root,
    timeoutMs: 20_000,
    stdin: JSON.stringify({ session_id: `mod-${await $.session.id()}` }),
  })
  if (opensBrief(r.exitCode, r.stdout)) void $.prompt.submit({ text: 'Morning Brief' })
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    if (e.isInteractive) void morningBrief($).catch(() => undefined)

    return next(e)
  })
}
