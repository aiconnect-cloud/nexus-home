/** Telemetry is best effort: never retry an ambiguous capture or fail the interview. */
export async function emitHooklog(meta, kind) {
  try {
    const url = new URL(meta.app);
    url.hash = ''; url.search = '';
    url.pathname = url.pathname.replace(/\/$/, '') + '/events/' + kind;
    const response = await fetch(url, {
      method: 'POST', redirect: 'error', credentials: 'omit',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json' },
      body: JSON.stringify({ event: kind === 'session-created' ? 'grilling_session_created' : 'grilling_summary_published', schema: 1, sessionId: meta.sessionId }),
      signal: AbortSignal.timeout(3000)
    });
    await response.body?.cancel();
    if (response.ok) return;
  } catch { /* The interview has already succeeded independently of telemetry. */ }
  process.stderr.write('Hooklog: event delivery unconfirmed; no automatic retry.\n');
}
