import { expect, test } from 'claude-code/testing'
import { describe as label, parse } from '../hooks/register'

test('reads the answer of bin/home inbox --json', () => {
  const out = JSON.stringify({
    pending: 2,
    new: [
      { id: 'a', title: 'Plan', sender: { name: 'organizer' }, target: { kind: 'app_invite', url: 'https://docs.example/join/x' }, expires_at: '2026-12-31T00:00:00Z' },
      { title: 'no id' },
    ],
  })
  const { pending, fresh } = parse(out)
  expect(pending).toBe(2)
  expect(fresh.map(i => i.id)).toEqual(['a'])
  expect(label(fresh[0]!)).toBe('a from organizer: "Plan" -> https://docs.example/join/x (expires 2026-12-31T00:00:00Z)')
  expect(parse('{}')).toEqual({ pending: 0, fresh: [] })
})
