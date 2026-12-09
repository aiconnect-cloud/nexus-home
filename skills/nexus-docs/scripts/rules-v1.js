/* Rules v1: new operations are additive. */
(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.NexusDocsRules = api;
})(typeof globalThis === 'object' ? globalThis : this, function () {
  'use strict';
  const normalize = text => text.replace(/\s+/g, ' ').trim();
  const object = v => v !== null && typeof v === 'object' && !Array.isArray(v);
  const has = (o,k) => Object.prototype.hasOwnProperty.call(o,k);
  function blockType(md) {
    if (typeof md !== 'string' || !md.trim() || md.length > 10000 || md.includes('\r')) return null;
    const lines = md.split('\n');
    if (/^```[^`]*$/.test(lines[0])) return lines.length >= 2 && lines.at(-1) === '```' && !lines.slice(1,-1).some(l => /^```/.test(l)) ? 'code' : null;
    if (lines.some(l => !l.trim())) return null;
    const type = line => /^#{1,6}(?:\s|$)/.test(line) ? 'heading' : /^(?:[-*+] |\d+\. )/.test(line) ? 'list' : line.startsWith('|') ? 'table' : line.startsWith('>') ? 'quote' : /^!\[[^\]]*\]\(.+\)$/.test(line) ? 'image' : /^```/.test(line) ? 'code' : 'paragraph';
    const first = type(lines[0]);
    if (first === 'heading' || first === 'image') return lines.length === 1 ? first : null;
    if (first === 'list') return lines.slice(1).every(l => /^(?: {2,}|\t)\S/.test(l) || /^(?: {2,}|\t).+/.test(l)) ? first : null;
    if (first === 'code') return null;
    return lines.every(l => type(l) === first) ? first : null;
  }
  function state() { return { rulesVersion: null, name: 'Untitled session', documents: Object.create(null), deletedDocuments: new Map(), seen: Object.create(null), seenMessages: Object.create(null), ignored: [], cursor: null }; }
  function schema(j) {
    if (!object(j) || j.protocol !== 'nexus-docs' || j.version !== 1 || typeof j.id !== 'string' || !j.id.trim() || typeof j.doc !== 'string' || !/^[a-z0-9][a-z0-9-]{0,63}$/.test(j.doc) || !object(j.data)) return false;
    const d = j.data;
    const note = d.note === undefined || typeof d.note === 'string' && d.note.length <= 280;
    const title = value => typeof value === 'string' && !!value.trim() && value.length <= 120;
    if (j.kind === 'delete') return Object.keys(d).length === 0;
    if (j.kind === 'rename') return title(d.title);
    if (j.kind === 'decide') return typeof d.proposal === 'string' && typeof d.decision === 'string' && note;
    if (j.kind === 'propose') {
      if (typeof d.id !== 'string' || !note) return false;
      if (d.type === 'rename') return d.target === 'title' && title(d.title);
      if (d.type === 'insert_after') return (d.target === null || typeof d.target === 'string') && Array.isArray(d.blocks) && d.blocks.length > 0 && d.blocks.every(b => object(b) && typeof b.id === 'string' && typeof b.md === 'string');
      if (typeof d.target !== 'string') return false;
      if (d.type === 'comment') return typeof d.text === 'string' && !!d.text.trim() && d.text.length <= 600;
      return ['replace','remove'].includes(d.type) && typeof d.guard === 'string' && (d.type !== 'replace' || typeof d.md === 'string');
    }
    if (['create','insert','rewrite'].includes(j.kind)) {
      if (!Array.isArray(d.blocks) || (j.kind !== 'rewrite' && !d.blocks.length)) return false;
      if (!d.blocks.every(b => object(b) && typeof b.md === 'string' && (j.kind === 'rewrite' ? b.id === undefined || typeof b.id === 'string' : typeof b.id === 'string'))) return false;
      if (j.kind === 'create') return typeof d.title === 'string' && !!d.title.trim() && d.title.length <= 120;
      if (j.kind === 'insert') return d.after === null || typeof d.after === 'string';
      return true;
    }
    if (j.kind === 'replace' || j.kind === 'remove') return typeof d.target === 'string' && typeof d.guard === 'string' && (j.kind !== 'replace' || typeof d.md === 'string');
    return false;
  }
  function idFailure(id, author, reference) {
    if (reference && id.startsWith(author + '-m') && /^\d+\.\d+$/.test(id.slice(author.length+2))) return null;
    const m = /^(.*)-([1-9]\d*)$/.exec(id);
    if (!m) return 'invalid_id';
    return m[1] !== author ? 'foreign_prefix' : null;
  }
  function guardMatches(md, guard) {
    const text = normalize(md), g = normalize(guard);
    return g.length >= Math.min(20,text.length) && text.startsWith(g);
  }
  const proposalList = doc => Object.values(doc.proposals || {});
  const queue = p => (['replace','remove'].includes(p.type) ? 'edit' : p.type) + ':' + p.target;
  function proposalCounts(doc) {
    const list = proposalList(doc);
    return { pending:list.filter(p => p.status === 'pending').length, resolved:list.filter(p => ['accepted','refused','acknowledged','dismissed'].includes(p.status)).length };
  }
  function watchEvents(before,after,agent) {
    const events = [];
    const deleted = [...after.deletedDocuments.values()].filter(doc => !before.deletedDocuments.has(doc.docId));
    for (const doc of [...Object.values(after.documents), ...deleted]) {
      for (const p of proposalList(doc)) {
        const old = before.documents[doc.docId]?.proposals?.[p.id];
        const pendingForOwner = doc.owner === agent && !old && p.status === 'pending';
        const changedForProposer = p.author === agent && p.status !== 'pending' && old?.status !== p.status;
        if (pendingForOwner || changedForProposer) events.push({doc:doc.docId,proposal:p.id,event:p.status,proposalState:p});
      }
    }
    return events;
  }
  function blockHistory(doc,target) { return proposalList(doc).filter(p => p.target === target && p.status !== 'pending'); }
  function staleProposals(doc,before,cursor,renamed=false,acceptedTarget) {
    for (const p of proposalList(doc)) {
      if (p.status !== 'pending') continue;
      const block = doc.blocks.find(b => b.id === p.target);
      const stale = p.type === 'rename' ? renamed : p.target !== null && (!block || ['replace','remove'].includes(p.type) && (before.get(p.target) !== block.md || p.target === acceptedTarget));
      if (stale) doc.proposals[p.id] = { ...p, status:'stale', statusCursor:String(cursor) };
    }
  }
  function propose(doc,d,m) {
    const id = /^(.*)-p([1-9]\d*)$/.exec(d.id);
    if (!id) return 'invalid_id';
    if (id[1] !== m.agentId) return 'foreign_prefix';
    if (has(doc.reserved,d.id)) return 'id_exists';
    const target = doc.blocks.find(b => b.id === d.target);
    if (d.type !== 'rename' && d.target !== null && !target) return 'unknown_target';
    if (['replace','remove'].includes(d.type) && !guardMatches(target.md,d.guard)) return 'target_mismatch';
    if (d.type === 'replace' && !blockType(d.md)) return 'malformed_block';
    if (d.type === 'insert_after') {
      if (d.blocks.some(b => !blockType(b.md))) return 'malformed_block';
      for (const b of d.blocks) { const why = idFailure(b.id,m.agentId,false); if (why) return why; }
      const ids = d.blocks.map(b => b.id);
      if (new Set(ids).size !== ids.length || ids.some(id => has(doc.reserved,id))) return 'id_exists';
    }
    const p = { id:d.id, type:d.type, author:m.agentId, target:d.target, status:'pending', proposalCursor:String(m.cursor), original:d.type === 'rename' ? doc.title : target?.md || '' };
    const fields = {replace:['guard','md'],remove:['guard'],insert_after:['blocks'],rename:['title'],comment:['text']}[d.type].concat('note');
    for (const field of fields) if (has(d,field)) p[field] = field === 'blocks' ? d.blocks.map(b => ({id:b.id,md:b.md})) : d[field];
    doc.proposals = { ...doc.proposals };
    for (const old of proposalList(doc)) if (old.author === p.author && old.status === 'pending' && queue(old) === queue(p)) doc.proposals[old.id] = { ...old, status:'superseded', statusCursor:String(m.cursor), supersededBy:p.id };
    doc.proposals[p.id] = p;
    doc.reserved[p.id] = p;
    return null;
  }
  function decide(doc,d,m) {
    const p = doc.proposals?.[d.proposal];
    if (!p) return 'unknown_proposal';
    if (p.status === 'stale') return 'stale_proposal';
    if (p.status !== 'pending') return 'proposal_not_pending';
    if (!(p.type === 'comment' ? ['acknowledge','dismiss'] : ['accept','refuse']).includes(d.decision)) return 'invalid_decision';
    const before = new Map(doc.blocks.map(b => [b.id,b.md]));
    if (d.decision === 'accept') {
      if (p.type === 'insert_after' && p.blocks.some(b => has(doc.reserved,b.id))) {
        doc.proposals = { ...doc.proposals, [p.id]:{...p,status:'stale',statusCursor:String(m.cursor)} };
        return 'id_exists';
      }
      if (p.type === 'rename') doc.title = p.title;
      else if (p.type === 'insert_after') {
        const blocks = p.blocks.map(b => ({...b,author:p.author,createdCursor:String(m.cursor),updatedCursor:String(m.cursor)}));
        doc.blocks.splice(p.target === null ? 0 : doc.blocks.findIndex(b => b.id === p.target)+1,0,...blocks);
        for (const b of blocks) doc.reserved[b.id] = b;
      } else {
        const at = doc.blocks.findIndex(b => b.id === p.target);
        if (p.type === 'remove') doc.blocks.splice(at,1);
        else { const b = {...doc.blocks[at],md:p.md,updatedCursor:String(m.cursor)}; doc.blocks[at] = b; doc.reserved[b.id] = b; }
      }
    }
    const statuses = {accept:'accepted',refuse:'refused',acknowledge:'acknowledged',dismiss:'dismissed'};
    doc.proposals = { ...doc.proposals, [p.id]:{...p,status:statuses[d.decision],decisionCursor:String(m.cursor),statusCursor:String(m.cursor),...(has(d,'note')?{decisionNote:d.note}:{})} };
    if (d.decision === 'accept') staleProposals(doc,before,m.cursor,p.type === 'rename',['replace','remove'].includes(p.type)?p.target:undefined);
    return null;
  }
  function apply(s, m) {
    const j = m.json;
    if (!schema(j) || m.verified !== true || !/^(?!\.{1,2}$)[a-zA-Z0-9._-]{1,128}$/.test(m.agentId || '') || /^(?:nexus-docs$|system$|(?:nexus-)?viewer-)/.test(m.agentId)) return 'invalid_message';
    const old = s.documents[j.doc], d = j.data;
    if (j.kind === 'create' ? old || s.deletedDocuments.has(j.doc) : !old) return j.kind === 'create' ? 'doc_exists' : 'unknown_doc';
    if (j.kind === 'propose') {
      if (old.owner === m.agentId) return 'owner_proposes';
      const why = propose(old,d,m); if (why) return why;
      s.documents[j.doc] = {...old,updatedCursor:String(m.cursor)}; return null;
    }
    if (old && old.owner !== m.agentId) return 'not_owner';
    if (j.kind === 'delete') {
      const proposals = Object.fromEntries(proposalList(old).map(p => [
        p.id, p.status === 'pending' ? {...p,status:'stale',statusCursor:String(m.cursor),statusReason:'document_deleted'} : p
      ]));
      s.deletedDocuments.set(j.doc,{docId:j.doc,proposals});
      delete s.documents[j.doc];
      return null;
    }
    if (j.kind === 'decide') {
      const why = decide(old,d,m);
      if (!why || why === 'id_exists') s.documents[j.doc] = {...old,updatedCursor:String(m.cursor)};
      return why;
    }
    if (j.kind === 'rename') {
      old.title = d.title; old.proposals = {...old.proposals}; staleProposals(old,new Map(old.blocks.map(b => [b.id,b.md])),m.cursor,true);
      s.documents[j.doc] = {...old,updatedCursor:String(m.cursor)}; return null;
    }
    const entries = ['create','insert','rewrite'].includes(j.kind) ? d.blocks : [], refs = j.kind === 'rewrite';
    for (const b of entries) if (b.id !== undefined) { const why = idFailure(b.id,m.agentId,refs); if (why) return why; }
    const ids = entries.filter(b => b.id !== undefined).map(b => b.id);
    if (new Set(ids).size !== ids.length || (!refs && old && ids.some(id => has(old.reserved,id)))) return 'id_exists';
    if (entries.some(b => !blockType(b.md)) || (j.kind === 'replace' && !blockType(d.md))) return 'malformed_block';
    if (j.kind === 'insert' && d.after !== null && !old.blocks.some(b => b.id === d.after)) return 'unknown_target';
    if (refs && ids.some(id => !has(old.reserved,id))) return 'unknown_target';
    const target = ['replace','remove'].includes(j.kind) ? old.blocks.find(b => b.id === d.target) : null;
    if (['replace','remove'].includes(j.kind) && !target) return 'unknown_target';
    if (target && !guardMatches(target.md,d.guard)) return 'target_mismatch';
    const doc = old || { docId:j.doc, title:d.title, owner:m.agentId, blocks:[], reserved:Object.create(null), proposals:Object.create(null) };
    const before = new Map(doc.blocks.map(b => [b.id,b.md]));
    const make = (id,md) => ({ id,md,author:m.agentId,createdCursor:String(m.cursor),updatedCursor:String(m.cursor) });
    const update = (b,md) => ({ ...b, md, updatedCursor: b.md === md ? b.updatedCursor : String(m.cursor) });
    if (j.kind === 'create' || j.kind === 'insert') {
      const added = entries.map(b => make(b.id,b.md));
      const at = j.kind === 'create' || d.after === null ? 0 : doc.blocks.findIndex(b => b.id === d.after)+1;
      doc.blocks.splice(at,0,...added);
      added.forEach(b => { doc.reserved[b.id] = b; });
    } else if (j.kind === 'replace') {
      const b = update(target,d.md); doc.blocks[doc.blocks.indexOf(target)] = b; doc.reserved[b.id] = b;
    } else if (j.kind === 'remove') doc.blocks.splice(doc.blocks.indexOf(target),1);
    else {
      const used = new Set(ids);
      const result = entries.map(b => b.id === undefined ? null : update(doc.reserved[b.id],b.md));
      entries.forEach((b,i) => {
        if (result[i]) return;
        const match = doc.blocks.find(v => !used.has(v.id) && normalize(v.md) === normalize(b.md));
        if (match) { used.add(match.id); result[i] = update(match,b.md); }
      });
      // A positional match needs both neighbours, each already matched, with exactly one old gap.
      entries.forEach((b,i) => {
        if (result[i] || !result[i-1] || !result[i+1]) return;
        const left = doc.blocks.findIndex(v => v.id === result[i-1].id), right = doc.blocks.findIndex(v => v.id === result[i+1].id);
        if (left >= 0 && right === left+2 && !used.has(doc.blocks[left+1].id)) {
          const match = doc.blocks[left+1]; used.add(match.id); result[i] = update(match,b.md);
        }
      });
      const next = result.map((b,i) => b || make(m.agentId+'-m'+m.cursor+'.'+(i+1),entries[i].md));
      if (next.some((b,i) => !result[i] && has(doc.reserved,b.id))) return 'id_exists';
      doc.blocks = next;
      doc.blocks.forEach(b => { doc.reserved[b.id] = b; });
    }
    doc.updatedCursor = String(m.cursor);
    if (proposalList(doc).length) { doc.proposals = {...doc.proposals}; staleProposals(doc,before,m.cursor); }
    // The UI needs a new reference even when two accepted operations share a cursor.
    s.documents[j.doc] = { ...doc };
    return null;
  }
  function consume(s,m) {
    if (!/^(0|[1-9]\d*)$/.test(String(m.cursor))) return null;
    if (s.cursor !== null && BigInt(m.cursor) < BigInt(s.cursor)) return null;
    if (typeof m.id === 'string') {
      if (has(s.seenMessages,m.id)) return null;
      s.seenMessages[m.id] = true;
    }
    s.cursor = String(m.cursor);
    if (m.agentId === 'system' && String(m.cursor) === '0') {
      try { const meta = JSON.parse(m.text); if (meta.protocol === 'nexus-docs' && Number.isInteger(meta.rulesVersion)) { s.rulesVersion=meta.rulesVersion; if (typeof meta.name === 'string') s.name=meta.name; } } catch (_) { /* not a Docs session */ }
      return null;
    }
    if (m.json && m.json.protocol === 'nexus-docs' && m.json.kind === 'receipt') return null;
    if (m.agentId === 'system') return null;
    const key = JSON.stringify([m.agentId,m.json && m.json.id]);
    if (m.verified === true && m.json && typeof m.json.id === 'string') { if (has(s.seen,key)) return null; s.seen[key]=true; }
    // Session metadata belongs to the verified creator, never to a document or its receipts.
    if (m.json?.protocol === 'nexus-docs' && m.json.kind === 'session_meta') {
      const j=m.json,name=j.data?.name;
      if (s.rulesVersion===1 && m.agentId==='nexus-docs' && m.verified===true && j.version===1 && typeof j.id==='string' && j.id.trim() && !has(j,'doc') && object(j.data) && typeof name==='string' && name.length<=80 && !/[\r\n]/.test(name)) s.name=name.trim()||'Untitled session';
      return null;
    }
    if (m.json?.protocol === 'nexus-docs' && m.json.kind === 'files') return null;
    const reason = s.rulesVersion === 1 ? apply(s,m) : 'unsupported_rules';
    const outcome = { cursor:String(m.cursor), agentId:m.agentId, ref:m.json && m.json.id || null, accepted:!reason };
    if (reason) { outcome.reason=reason; s.ignored.push(outcome); }
    return outcome;
  }
  function replay(messages) { const s=state(); messages.forEach(m => consume(s,m)); return s; }
  function markdown(doc) {
    return '# '+doc.title+'\n\n'+doc.blocks.map((b,i) => {
      const prev=doc.blocks[i-1]; return (i ? blockType(b.md)==='list' && blockType(prev.md)==='list' ? '\n' : '\n\n' : '')+b.md;
    }).join('')+'\n';
  }
  return { version:1, normalize, blockType, guardMatches, proposalCounts, blockHistory, watchEvents, state, consume, replay, markdown };
});
