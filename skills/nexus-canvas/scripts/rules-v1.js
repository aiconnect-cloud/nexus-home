/* Protocol v0 (wire version 1). The browser and Node use the same reducer. */
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.NexusCanvasRules = factory();
})(globalThis, function () {
  "use strict";

  // Markdown parser adapted from Nexus Board's card-content.js.
  var word = /[\p{L}\p{N}_]/u;
  var punctuation = /[\\`*_{}\[\]()#+\-.!>]/;
  // Keep code and link destinations opaque when looking for an emphasis boundary.
  function atom(source, i) {
    var rest = source.slice(i), match = /^(`+)([^\n]*?)\1/.exec(rest);
    if (match) return { end: i + match[0].length, code: match[1].length === 1, text: match[2] };
    match = /^!?\[([^\]\n]+)\]\(/.exec(rest);
    if (!match) return null;
    var start = i + match[0].length, end = start, nesting = 1;
    for (; end < source.length && source[end] !== "\n"; end++) {
      if (source[end] === "(") nesting++;
      if (source[end] === ")" && --nesting === 0) return { end: end + 1, label: match[1], url: source.slice(start, end), image: rest[0] === "!" };
    }
    return null;
  }
  function closing(source, start, delimiter, depth) {
    if (depth > 12) return -1;
    for (var at = start; at < source.length;) {
      if (source[at] === "\\") { at += 2; continue; }
      var token = atom(source, at);
      if (token) { at = token.end; continue; }
      // A nested strong span must not close an outer single-star emphasis.
      if (delimiter === "*" && source.slice(at, at + 2) === "**") {
        var nested = closing(source, at + 2, "**", depth + 1);
        at = nested < 0 ? at + 2 : nested + 2; continue;
      }
      if (source.slice(at, at + delimiter.length) === delimiter && !/\s/.test(source[at - 1]) &&
          !(delimiter === "_" && word.test(source[at + 1] || ""))) return at;
      at++;
    }
    return -1;
  }
  function inline(source, depth) {
    if (depth > 12) return [{ text: source }];
    var out = [], i = 0;
    function literal(s) { var last = out[out.length - 1]; if (last && last.text !== undefined) last.text += s; else out.push({ text: s }); }
    while (i < source.length) {
      var rest = source.slice(i), match;
      if (source[i] === "\\" && punctuation.test(source[i + 1] || "")) { literal(source[i + 1]); i += 2; continue; }
      if ((match = /^(__+).*?\1/.exec(rest))) { literal(match[0]); i += match[0].length; continue; }
      var token = atom(source, i);
      if (token) {
        var url;
        try { url = token.url && /^https?:\/\//i.test(token.url) && !/[\\\s\u0000-\u001f]/.test(token.url) ? new URL(token.url) : null; } catch (_) { url = null; }
        if (token.code && token.text) out.push({ type: "code", children: [{ text: token.text }] });
        else if (!token.image && url && (url.protocol === "http:" || url.protocol === "https:")) out.push({ type: "a", href: url.href, children: inline(token.label, depth + 1) });
        else literal(source.slice(i, token.end));
        i = token.end; continue;
      }
      var delimiter = rest.slice(0, 3) === "***" ? "***" : rest.slice(0, 2) === "**" ? "**" : (source[i] === "*" || source[i] === "_" ? source[i] : null);
      if (delimiter && !/\s/.test(source[i + delimiter.length] || " ") && !(delimiter === "_" && word.test(source[i - 1] || ""))) {
        var found = closing(source, i + delimiter.length, delimiter, 0);
        if (found > i + delimiter.length) {
          var children = inline(source.slice(i + delimiter.length, found), depth + 1);
          if (delimiter === "***") children = [{ type: "strong", children: children }];
          out.push({ type: delimiter === "**" ? "strong" : "em", children: children }); i = found + delimiter.length; continue;
        }
      }
      literal(source[i++]);
    }
    return out;
  }
  function blocks(source) {
    var out = [], lines = source.split("\n"), fenced = null;
    function literalLine(line) {
      var previous = out[out.length - 1];
      if (previous && previous.literal) previous.children.push({ text: "\n" + line });
      else out.push({ type: "p", literal: true, children: [{ text: line }] });
    }
    lines.forEach(function (line) {
      var fence = /^\s*(`{3,}|~{3,})([^`~]*)$/.exec(line), item;
      if (fenced || fence || /^\s*(?:#{1,6}\s|>|\|)/.test(line)) {
        literalLine(line);
        if (fenced) { if (fence && fence[1][0] === fenced[0] && fence[1].length >= fenced.length && !fence[2].trim()) fenced = null; }
        else if (fence) fenced = fence[1];
      } else if ((item = /^\s*(?:(\d+)\. |[-*] )(.*)$/.exec(line))) {
        // HTML li.value is a signed 32-bit integer. Larger markers remain literal everywhere.
        if (item[1] !== undefined && Number(item[1]) > 2147483647) { literalLine(line); return; }
        var ordered = item[1] !== undefined, list = out[out.length - 1];
        if (!list || list.type !== "list" || list.ordered !== ordered) { list = { type: "list", ordered: ordered, items: [] }; out.push(list); }
        list.items.push({ number: item[1], children: inline(item[2], 0) });
      } else if (!line) out.push({ type: "blank" });
      else {
        var paragraph = out[out.length - 1];
        if (!paragraph || paragraph.type !== "p" || paragraph.literal) { paragraph = { type: "p", children: [] }; out.push(paragraph); }
        else if (paragraph.children.length) paragraph.children.push({ text: "\n" });
        paragraph.children = paragraph.children.concat(inline(line, 0));
      }
    });
    return out;
  }
  function plainInline(nodes) { return nodes.map(function (n) { return n.text !== undefined ? n.text : plainInline(n.children); }).join(""); }

  function visibleLines(text = "") {
    return blocks(text).flatMap(block => block.type === "list"
      ? block.items.map(item => plainInline(item.children))
      : block.type === "blank" ? [""] : plainInline(block.children).split("\n"));
  }

  const protocol = "nexus-canvas";
  const version = 1;
  const host = "nexus-canvas";
  const histories = new WeakMap();
  const decimal = /^[0-9]+$/;
  const slideId = /^[a-z0-9][a-z0-9-]{0,63}$/;
  const opId = /^[A-Za-z0-9._-]{1,64}$/;
  const agentId = /^[A-Za-z0-9._-]{1,128}$/;
  const controls = /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/;
  const has = (value, key) => Object.hasOwn(value, key);
  const object = value => value !== null && typeof value === "object" && !Array.isArray(value);
  const matches = (value, pattern) => typeof value === "string" && pattern.test(value);
  const shape = (value, required, optional = []) => object(value) &&
    required.every(key => has(value, key)) &&
    Object.keys(value).every(key => required.includes(key) || optional.includes(key));
  const line = (value, max) => typeof value === "string" && value.length <= max && !controls.test(value);
  const validSessionName = value => line(value, 80);
  const title = value => line(value, 120) && value.trim().length > 0;
  const normalize = value => value.normalize("NFC").replace(/\s+/gu, " ").trim();

  function state() {
    const result = { rulesVersion: null, name: "Untitled session", control: "agent", presentation: null };
    histories.set(result, { cursor: null, messages: new Set(), operations: new Set(), greeting: false });
    return result;
  }

  function validImage(image) {
    if (!shape(image, ["url"], ["alt"]) || !line(image.url, 2048) ||
        !image.url.startsWith("https://") || /[\s\\]/u.test(image.url) ||
        (has(image, "alt") && !line(image.alt, 200))) return false;
    try {
      const url = new URL(image.url);
      return url.protocol === "https:" && !url.username && !url.password;
    } catch {
      return false;
    }
  }

  function slideProblem(slide) {
    if (!shape(slide, ["id", "layout", "title"], ["text", "image"])) return "Use only id, layout, title, text and image in a slide.";
    if (!matches(slide.id, slideId)) return "Use a lowercase slide id with letters, digits and hyphens, up to 64 units.";
    if (!title(slide.title)) return "Give the slide a one-line title of 1 to 120 units.";
    if (!["one-column", "two-columns"].includes(slide.layout)) return "Choose one-column or two-columns.";
    if (has(slide, "text") && (typeof slide.text !== "string" || slide.text.length > 600 ||
        controls.test(slide.text.replaceAll("\n", "")))) return "Use up to 600 units of slide text with newline as the only control character.";
    if (has(slide, "image") ? !validImage(slide.image) : slide.layout === "two-columns") {
      return "Provide a public HTTPS image URL and optional one-line alt text; two-columns requires an image.";
    }
    return null;
  }

  function operationProblem(op) {
    if (!shape(op, ["protocol", "version", "id", "kind", "data"])) return "Use exactly protocol, version, id, kind and data.";
    if (op.version !== version) return "Use Canvas envelope version 1.";
    if (!matches(op.id, opId)) return "Use an operation id of 1 to 64 letters, digits, dots, underscores or hyphens.";
    const { kind, data } = op;
    switch (kind) {
      case "create": {
        if (!shape(data, ["title"], ["slides"]) || !title(data.title)) return "Give create a one-line title of 1 to 120 units and optionally slides.";
        if (!has(data, "slides")) return null;
        if (!Array.isArray(data.slides) || data.slides.length > 10) return "Give create an array of up to 10 slides.";
        const ids = new Set();
        for (const slide of data.slides) {
          const problem = slideProblem(slide);
          if (problem) return problem;
          if (ids.has(slide.id)) return "Give each slide in create a different id.";
          ids.add(slide.id);
        }
        return null;
      }
      case "slide":
        if (!shape(data, ["slide"], ["after"])) return "Give slide a whole slide object and optionally after.";
        if (has(data, "after") && data.after !== null &&
            (!matches(data.after, slideId) || data.after === data.slide?.id)) {
          return "Set after to null or the id of a different slide.";
        }
        return slideProblem(data.slide);
      case "remove":
      case "goto":
        return shape(data, ["slide"]) && matches(data.slide, slideId) ? null : "Provide just the target slide id.";
      case "highlight":
        return shape(data, ["slide", "quote"]) && matches(data.slide, slideId) &&
          line(data.quote, 200) && data.quote.length > 0 ? null : "Provide a slide id and a one-line quote of 1 to 200 units.";
      default:
        return "Choose create, slide, remove, goto or highlight.";
    }
  }

  function readGreeting(result, text) {
    let greeting;
    try { greeting = JSON.parse(text); } catch { return; }
    if (greeting?.protocol !== protocol || !Number.isInteger(greeting.rulesVersion) ||
        !validSessionName(greeting.name)) return;
    result.rulesVersion = greeting.rulesVersion;
    result.name = greeting.name.trim() || "Untitled session";
  }

  function applyHost(result, op) {
    if (op.version !== version || !matches(op.id, opId) || !object(op.data)) return;
    const { kind, data } = op;
    if (kind === "control" && ["agent", "human"].includes(data.control)) result.control = data.control;
    if (kind === "session_meta" && validSessionName(data.name)) result.name = data.name.trim() || "Untitled session";
    if (kind === "goto" && result.presentation?.slides.some(slide => slide.id === data.slide)) {
      result.presentation.currentSlide = data.slide;
    }
  }

  function consume(result, message) {
    const history = histories.get(result);
    const { cursor, agentId: sender, json: op } = message;
    if (!matches(cursor, decimal) || (history.cursor !== null && BigInt(cursor) < BigInt(history.cursor))) return null;
    history.cursor = cursor;
    if (typeof message.id === "string") {
      if (history.messages.has(message.id)) return null;
      history.messages.add(message.id);
    }
    if (sender === "system") {
      if (BigInt(cursor) === 0n && !history.greeting) {
        history.greeting = true;
        readGreeting(result, message.text);
      }
      return null;
    }
    if (!object(op) || op.protocol !== protocol || op.kind === "receipt") return null;

    const verified = message.verified === true;
    if (verified && typeof op.id === "string") {
      const key = JSON.stringify([sender, op.id]);
      if (history.operations.has(key)) return null;
      history.operations.add(key);
    }

    const outcome = { cursor, agentId: sender, ref: op.id, kind: op.kind, accepted: true };
    const refuse = (reason, detail) => ({ ...outcome, accepted: false, reason, detail });
    if (result.rulesVersion !== version) return refuse("unsupported_rules", "Open a Canvas session using rules version 1.");
    if (sender === host && verified) {
      applyHost(result, op);
      return null;
    }
    if (!verified || !matches(sender, agentId) || [".", "..", host].includes(sender) ||
        sender.startsWith("viewer-") || sender.startsWith("nexus-viewer-")) {
      return refuse("invalid_message", "Join with a verified, non-reserved agent identity.");
    }
    const problem = operationProblem(op);
    if (problem) return refuse("invalid_message", problem);

    const { kind, data } = op;
    const presentation = result.presentation;
    if (kind === "create") {
      if (presentation) return refuse("presentation_exists", "this session already has a presentation, created by " + presentation.owner);
      const slides = (data.slides || []).map(slide => stamp(slide, cursor));
      result.presentation = {
        title: data.title, owner: sender, currentSlide: slides[0]?.id ?? null,
        createdCursor: cursor, updatedCursor: cursor, slides
      };
      return outcome;
    }

    if (!presentation) return refuse("no_presentation", "Send create before changing or presenting slides.");
    if (presentation.owner !== sender) return refuse("not_owner", "the presentation belongs to " + presentation.owner);
    if (result.control === "human" && (kind === "goto" || kind === "highlight")) {
      return refuse("human_control", "the host has control; goto and highlight are refused until it gives control back");
    }
    const slides = presentation.slides;
    if (kind === "slide") {
      const index = slides.findIndex(slide => slide.id === data.slide.id);
      if (index === -1 && slides.length === 100) return refuse("too_many_slides", "Remove a slide before adding another.");
      const after = slides.findIndex(slide => slide.id === data.after);
      if (typeof data.after === "string" && after === -1) return refuse("unknown_slide", "Use an existing slide id in after.");
      const replacement = stamp(data.slide, cursor, slides[index]?.createdCursor);
      if (index !== -1) slides.splice(index, 1);
      const position = data.after === null ? 0 : typeof data.after === "string"
        ? after + (index !== -1 && index < after ? 0 : 1) : index === -1 ? slides.length : index;
      slides.splice(position, 0, replacement);
      presentation.currentSlide ??= replacement.id;
      presentation.updatedCursor = cursor;
      return outcome;
    }

    const index = slides.findIndex(slide => slide.id === data.slide);
    if (index === -1) return refuse("unknown_slide", "Use the id of a slide in this presentation.");
    if (kind === "remove") {
      slides.splice(index, 1);
      if (presentation.currentSlide === data.slide) presentation.currentSlide = (slides[index] || slides.at(-1))?.id ?? null;
      presentation.updatedCursor = cursor;
    } else if (kind === "goto") {
      presentation.currentSlide = data.slide;
    } else {
      if (presentation.currentSlide !== data.slide) return refuse("not_current", "Move to that slide before highlighting it.");
      const quote = normalize(data.quote);
      if (!quote || !visibleLines(slides[index].text).some(text => normalize(text).includes(quote))) {
        return refuse("quote_not_found", "Quote the visible text of one line in the body of the slide.");
      }
    }
    return outcome;
  }

  function stamp(slide, cursor, createdCursor = cursor) {
    const stamped = { ...slide, createdCursor, updatedCursor: cursor };
    if (slide.image) stamped.image = { ...slide.image };
    return stamped;
  }

  function replay(messages) {
    const result = state();
    for (const message of messages) consume(result, message);
    return result;
  }

  function screen(result) {
    return { slide: result.presentation?.currentSlide ?? null, control: result.control };
  }

  function receipt(result, outcome) {
    if (!outcome || typeof outcome.ref !== "string" || !outcome.ref) return null;
    const { ref, agentId: agent, accepted, reason, detail } = outcome;
    return { protocol, version, kind: "receipt", ref, agent, accepted,
      ...(!accepted && { reason, detail }), state: screen(result) };
  }

  return { protocol, version, state, consume, replay, screen, visibleLines, blocks, normalize, receipt, validSessionName,
    cursor: result => histories.get(result).cursor };
});
