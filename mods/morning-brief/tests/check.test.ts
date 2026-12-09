import { expect, test } from 'claude-code/testing'
import { opensBrief } from '../hooks/register'

test('opens the brief only when the check hands it to this session', () => {
  expect(opensBrief(0, 'Morning Brief pending for 2026-12-08: follow skills/morning-brief/SKILL.md')).toBe(true)
  expect(opensBrief(0, '')).toBe(false)
  expect(opensBrief(0, 'Daily Wrap-up: it is past 18:00')).toBe(false)
  expect(opensBrief(1, 'Morning Brief pending for 2026-12-08')).toBe(false)
})
