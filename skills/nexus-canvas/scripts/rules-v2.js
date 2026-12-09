/* Rules 1–5 replay compatibility. Envelope version stays 1. */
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
  const rulesVersion = 6;
  const supportedRules = [1, 2, 3, 4, 5, 6];
  const defaultFonts = ["raleway", "roboto", "roboto-mono"];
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

  function validImage(image, extended = false) {
    if (!shape(image, ["url"], extended ? ["alt", "side", "size"] : ["alt"]) || !line(image.url, 2048) ||
        !image.url.startsWith("https://") || /[\s\\]/u.test(image.url) ||
        (has(image, "alt") && !line(image.alt, 200))) return false;
    try {
      const url = new URL(image.url);
      return url.protocol === "https:" && !url.username && !url.password;
    } catch {
      return false;
    }
  }

  function themeProblem(theme, fonts) {
    const color = value => matches(value, /^#[a-fA-F0-9]{6}$/);
    if (!shape(theme, ["background", "colors"], ["fonts"])) return "Give the theme a background and colors, and optionally fonts.";
    const bg = theme.background;
    if (!shape(bg, ["color"], ["gradient", "image"]) || !color(bg.color)) return "Give the background a color as #rrggbb, and optionally a gradient or an image.";
    if (has(bg, "gradient") && has(bg, "image")) return "Use a gradient or an image in the background, not both.";
    if (has(bg, "gradient") && (!shape(bg.gradient, ["to"], ["angle"]) || !color(bg.gradient.to) ||
        (has(bg.gradient, "angle") && (!Number.isInteger(bg.gradient.angle) || bg.gradient.angle < 0 || bg.gradient.angle > 359)))) {
      return "Give the gradient a to color as #rrggbb and optionally an angle from 0 to 359.";
    }
    if (has(bg, "image") && (!shape(bg.image, ["url"], ["veil"]) || !validImage({ url: bg.image.url }) ||
        (has(bg.image, "veil") && (!Number.isInteger(bg.image.veil) || bg.image.veil < 0 || bg.image.veil > 100)))) {
      return "Give the background image a public HTTPS url and optionally a veil from 0 to 100.";
    }
    if (!shape(theme.colors, ["title", "text"], ["accent", "card"]) || !Object.values(theme.colors).every(color)) {
      return "Give colors a title and a text color as #rrggbb, and optionally accent and card.";
    }
    if (has(theme, "fonts") && (!shape(theme.fonts, [], ["title", "text"]) ||
        !Object.values(theme.fonts).every(font => fonts.includes(font)))) {
      return "Choose the title and text fonts from " + fonts.join(", ") + ".";
    }
    return null;
  }

  function slideProblem(slide, rules = rulesVersion) {
    if (!shape(slide, ["id", "layout", "title"], rules >= 3 ? ["text", "image", "cards", "align"] : rules >= 2 ? ["text", "image", "cards"] : ["text", "image"])) return "Use only id, layout, title, text, image, cards (rules 2+) and align (rules 3+) in a slide.";
    if (!matches(slide.id, slideId)) return "Use a lowercase slide id with letters, digits and hyphens, up to 64 units.";
    if (!title(slide.title)) return "Give the slide a one-line title of 1 to 120 units.";
    if (!(rules === 1 ? ["one-column", "two-columns"] : ["one-column", "two-columns", "cards"]).includes(slide.layout)) return "Choose one-column, two-columns or cards (cards needs rules 2).";
    if (has(slide, "align")) {
      if (slide.layout !== "one-column") return "Use align only in a one-column slide.";
      if (!["left", "center"].includes(slide.align)) return "Choose left or center as the alignment.";
    }
    const cards = slide.layout === "cards";
    if (has(slide, "text") && !body(slide.text, cards ? 200 : 600)) return cards
      ? "Use up to 200 units of supporting text." : "Use up to 600 units of slide text with newline as the only control character.";
    if (cards) {
      if (has(slide, "image")) return "A cards slide has no image of its own. Put the image in a card.";
      if (!Array.isArray(slide.cards) || slide.cards.length < 2 || slide.cards.length > 4) return "Give a cards slide 2 to 4 cards.";
      for (const card of slide.cards) {
        if (!shape(card, ["title"], ["text", "image"]) || !line(card.title, 60) || !card.title.trim()) return "Give each card a one-line title of 1 to 60 units and only title, text and image.";
        if (has(card, "text") && !body(card.text, 200)) return "Use up to 200 units of card text with newline as the only control character.";
        if (has(card, "image") && !validImage(card.image)) return "A card image takes only a public HTTPS url and optional alt.";
      }
      return null;
    }
    if (has(slide, "cards")) return "Send cards only with the cards layout.";
    if (has(slide, "image") ? !validImage(slide.image, rules >= 2) : slide.layout === "two-columns") {
      return "Provide a public HTTPS image URL and optional one-line alt text; two-columns requires an image.";
    }
    if (slide.image && rules >= 2) {
      const sides = slide.layout === "one-column" ? ["top", "bottom"] : ["left", "right"];
      if (has(slide.image, "side") && !sides.includes(slide.image.side)) return "In a " + slide.layout + " slide the image goes " + sides.join(" or ") + ".";
      if (has(slide.image, "size") && !["small", "medium", "large"].includes(slide.image.size)) return "Choose small, medium or large as the image size.";
    }
    return null;
  }

  function body(text, max) {
    return typeof text === "string" && text.length <= max && !controls.test(text.replaceAll("\n", ""));
  }

  function operationProblem(op, rules, fonts) {
    if (!shape(op, ["protocol", "version", "id", "kind", "data"])) return "Use exactly protocol, version, id, kind and data.";
    if (op.version !== version) return "Use Canvas envelope version 1.";
    if (!matches(op.id, opId)) return "Use an operation id of 1 to 64 letters, digits, dots, underscores or hyphens.";
    const { kind, data } = op;
    switch (kind) {
      case "create": {
        if (!shape(data, ["title"], rules >= 5 ? ["slides", "theme"] : ["slides"]) || !title(data.title)) return rules >= 5
          ? "Give create a one-line title of 1 to 120 units and optionally slides and a theme."
          : "Give create a one-line title of 1 to 120 units and optionally slides.";
        if (has(data, "theme")) {
          const problem = themeProblem(data.theme, fonts);
          if (problem) return problem;
        }
        if (!has(data, "slides")) return null;
        if (!Array.isArray(data.slides) || data.slides.length > 10) return "Give create an array of up to 10 slides.";
        const ids = new Set();
        for (const slide of data.slides) {
          const problem = slideProblem(slide, rules);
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
        return slideProblem(data.slide, rules);
      case "propose":
        if (rules < 2) return "Choose create, slide, remove, goto or highlight.";
        if (!shape(data, ["type", "slide"], ["after", "read", "note"]) || !["add", "revise"].includes(data.type)) return "Propose an add or revise with a whole slide.";
        if (has(data, "note") && (!line(data.note, 280) || !data.note.length)) return "Use a one-line note of 1 to 280 units.";
        if (data.type === "revise") {
          if (has(data, "after") || !matches(data.read, decimal)) return "A revision needs read as a string of digits and no after.";
        } else if (has(data, "read") || (has(data, "after") && data.after !== null &&
            (!matches(data.after, slideId) || data.after === data.slide?.id))) return "An add accepts after, not read; use null or a different slide id.";
        return slideProblem(data.slide, rules);
      case "decide":
        if (rules < 2) return "Choose create, slide, remove, goto or highlight.";
        return shape(data, ["proposal", "decision"], ["note"]) && Number.isSafeInteger(data.proposal) && data.proposal > 0 &&
          ["accept", "refuse", "withdraw"].includes(data.decision) &&
          (!has(data, "note") || (line(data.note, 280) && data.note.length > 0)) ? null : "Give a proposal number, accept/refuse/withdraw, and optionally a one-line note of 1 to 280 units.";
      case "link":
      case "unlink":
        if (rules < 4) return rules >= 2 ? "Choose create, slide, remove, goto, highlight, propose or decide." : "Choose create, slide, remove, goto or highlight.";
        return shape(data, ["slide"]) && matches(data.slide, slideId) ? null : "Provide just the target slide id.";
      case "remove":
      case "goto":
        return shape(data, ["slide"]) && matches(data.slide, slideId) ? null : "Provide just the target slide id.";
      case "highlight":
        return shape(data, ["slide", "quote"]) && matches(data.slide, slideId) &&
          line(data.quote, 200) && data.quote.length > 0 ? null : "Provide a slide id and a one-line quote of 1 to 200 units.";
      case "theme":
        if (rules >= 5) {
          if (!shape(data, ["theme"])) return "Give theme exactly one field, theme, holding a theme object or null.";
          return data.theme === null ? null : themeProblem(data.theme, fonts);
        }
      default:
        return rules >= 5 ? "Choose create, slide, remove, goto, highlight, propose, decide, link, unlink or theme." : rules >= 4 ? "Choose create, slide, remove, goto, highlight, propose, decide, link or unlink." : rules >= 2 ? "Choose create, slide, remove, goto, highlight, propose or decide." : "Choose create, slide, remove, goto or highlight.";
    }
  }

  function readGreeting(result, text) {
    let greeting;
    try { greeting = JSON.parse(text); } catch { return; }
    if (greeting?.protocol !== protocol || !Number.isInteger(greeting.rulesVersion) ||
        !validSessionName(greeting.name)) return;
    result.rulesVersion = greeting.rulesVersion;
    result.name = greeting.name.trim() || "Untitled session";
    if (result.rulesVersion >= 2) {
      const limit = greeting.limits?.proposalsPerAgent;
      result.limits = { proposalsPerAgent: Number.isInteger(limit) && limit >= 1 && limit <= 50 ? limit : 5 };
    }
    if (result.rulesVersion >= 4) {
      const seconds = greeting.limits?.linkSeconds;
      result.limits.linkSeconds = Number.isInteger(seconds) && seconds >= 1 && seconds <= 30 ? seconds : 5;
      result.links = "live";
    }
    if (result.rulesVersion >= 5) {
      const fonts = greeting.fonts;
      result.fonts = Array.isArray(fonts) && fonts.length >= 1 && fonts.length <= 12 &&
        fonts.every(font => matches(font, /^[a-z0-9-]{1,32}$/)) && new Set(fonts).size === fonts.length
        ? [...fonts] : [...defaultFonts];
    }
  }

  function applyHost(result, op) {
    if (op.version !== version || !matches(op.id, opId) || !object(op.data)) return;
    const { kind, data } = op;
    if (result.rulesVersion >= 4 && kind === "links" && shape(data, ["links"]) && ["live", "paused"].includes(data.links)) result.links = data.links;
    if (kind === "control" && ["agent", "human"].includes(data.control)) result.control = data.control;
    if (kind === "session_meta" && validSessionName(data.name)) result.name = data.name.trim() || "Untitled session";
    if (kind === "goto" && result.presentation?.slides.some(slide => slide.id === data.slide)) {
      result.presentation.currentSlide = data.slide;
    }
  }

  // Text is only an adapter; the existing operation reducer remains authoritative.
  const imageLine = /^!\[([^\]]*)\]\((.*)\)$/;
  const fail = (reason, detail) => ({ problem: { reason, detail } });

  function parseText(text) {
    const [first, ...body] = text.replace(/\r\n?/g, '\n').replace(/\s+$/, '').split('\n');
    const [, word, rest = ''] = /^\s*(\S*)\s*([\s\S]*)$/.exec(first);
    const verb = word.toLowerCase();
    if (!['create', 'slide', 'remove', 'goto'].includes(verb)) {
      return fail('unknown_command', 'Start the message with create, slide, remove or goto. Anything else needs the Nexus Canvas skill.');
    }
    if (verb !== 'slide' && body.some(line => line.trim())) return fail('invalid_message', 'Only slide takes more than one line.');
    if (verb === 'create') {
      return rest ? { kind: 'create', data: { title: rest, slides: [] } }
        : fail('invalid_message', 'Give the presentation a title, as in create Title of the presentation.');
    }
    if (verb !== 'slide') {
      return slideId.test(rest) ? { kind: verb, data: { slide: rest } } : fail('invalid_message', 'Give one slide id, as in ' + verb + ' intro.');
    }
    const head = /^([^|\s]+)\s*\|\s*(.+)$/.exec(rest);
    if (!head) return fail('invalid_message', 'Start with the slide id and the title, as in slide intro | Title of the slide.');
    if (!slideId.test(head[1])) return fail('invalid_message', 'Write the slide id with lowercase letters, digits and hyphens, as in slide intro | Title of the slide.');
    const lines = []; let image;
    for (const line of body) {
      // O título já está na primeira linha. Um "# Título" no corpo apareceria como foi digitado.
      if (/^#{1,6}\s/.test(line)) return fail('invalid_message', 'A slide takes no heading lines. The title goes on the first line, after the slide id.');
      const picture = imageLine.exec(line.trim());
      if (!picture) { lines.push(line); continue; }
      if (image) return fail('invalid_message', 'Keep one image line in the slide.');
      if (!/^https:\/\/[^\s)]+$/.test(picture[2])) return fail('invalid_message', 'The image needs a public address that starts with https://.');
      image = { url: picture[2], ...(picture[1] && { alt: picture[1] }) };
    }
    const content = lines.join('\n').replace(/^\n+|\n+$/g, '');
    return { kind: 'slide', data: { slide: { id: head[1], layout: image ? 'two-columns' : 'one-column', title: head[2].trim(),
      ...(content && { text: content }), ...(image && { image }) } } };
  }

  function consume(result, message) {
    const isText = result.rulesVersion >= 6 && !["system", host].includes(message.agentId) &&
      !object(message.json) && typeof message.text === "string" && message.text.trim().length > 0;
    const parsed = isText ? parseText(message.text) : null;
    const op = isText ? { protocol, version, id: "text", kind: parsed.kind, data: parsed.data } : message.json;
    const slides = result.presentation?.slides || [];
    const replacing = op?.kind === "slide" && slides.some(slide => slide.id === op.data?.slide?.id);
    const outcome = consumeOperation(result, isText ? { ...message, json: op, textCommand: true, textProblem: parsed.problem } : message);
    if (!outcome) return null;
    if (isText) {
      delete outcome.ref;
      outcome.replyTo = message.id;
      if (outcome.reason === "not_owner" || outcome.reason === "presentation_exists") {
        outcome.detail = outcome.reason === "presentation_exists"
          ? "this session already has a presentation, created by " + result.presentation.owner
          : "the presentation belongs to " + result.presentation.owner;
        outcome.detail += outcome.reason === "presentation_exists" && result.presentation.owner === message.agentId
          ? "; add slides with slide" : "; proposing a slide needs the Nexus Canvas skill";
      }
      if (outcome.reason === "unknown_slide") {
        const ids = slides.map(slide => slide.id);
        const list = ids.length < 2 ? ids.join("") : ids.slice(0, -1).join(", ") + " and " + ids.at(-1);
        const detail = "no slide has the id " + op.data.slide + (ids.length ? "; the slides are " + list : "; the presentation has no slides yet");
        outcome.detail = detail.length <= 200 ? detail : "Use an existing slide id; this presentation has " + slides.length + " slides.";
      }
    }
    if (outcome.accepted) {
      const total = result.presentation?.slides.length || 0;
      const count = total + (total === 1 ? " slide" : " slides");
      outcome.summary = op.kind === "create" ? "presentation created: " + result.presentation.title
        : op.kind === "slide" ? "slide " + op.data.slide.id + (replacing ? " replaced, " : " added, ") + count
        : op.kind === "remove" ? "slide " + op.data.slide + " removed, " + count
        : op.kind === "goto" ? "on screen: " + op.data.slide : op.kind + " accepted";
    }
    return outcome;
  }

  function consumeOperation(result, message) {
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
    if (!message.textCommand && verified && typeof op.id === "string") {
      const key = JSON.stringify([sender, op.id]);
      if (history.operations.has(key)) return null;
      history.operations.add(key);
    }

    const outcome = { cursor, agentId: sender, ref: op.id, kind: op.kind, accepted: true };
    const refuse = (reason, detail) => ({ ...outcome, accepted: false, reason, detail });
    if (!supportedRules.includes(result.rulesVersion)) return refuse("unsupported_rules", "Reload Canvas or update your client to support this session’s rules version.");
    if (sender === host && verified) {
      applyHost(result, op);
      return null;
    }
    if (!verified || !matches(sender, agentId) || [".", "..", host].includes(sender) ||
        sender.startsWith("viewer-") || sender.startsWith("nexus-viewer-")) {
      return refuse("invalid_message", "Join with a verified, non-reserved agent identity.");
    }
    if (message.textProblem) return refuse(message.textProblem.reason, message.textProblem.detail);
    const problem = operationProblem(op, result.rulesVersion, result.fonts);
    if (problem) return refuse("invalid_message", problem);

    const { kind, data } = op;
    if (kind === "propose" && data.type === "revise" && BigInt(data.read) >= BigInt(cursor)) {
      return refuse("invalid_message", "read must be below the cursor of this proposal.");
    }
    const presentation = result.presentation;
    if (kind === "create") {
      if (presentation) return refuse("presentation_exists", "this session already has a presentation, created by " + presentation.owner + (result.rulesVersion >= 2 ? "; send a proposal with propose" : ""));
      const slides = (data.slides || []).map(slide => stamp(slide, cursor));
      result.presentation = {
        title: data.title, owner: sender, currentSlide: slides[0]?.id ?? null,
        createdCursor: cursor, updatedCursor: cursor, slides, ...(result.rulesVersion >= 2 && { proposals: [] }),
        ...(has(data, "theme") && { theme: structuredClone(data.theme) })
      };
      return outcome;
    }

    if (!presentation) return refuse("no_presentation", kind === "propose" ? "the session has no presentation yet, so there is nothing to propose to" : "Send create before changing or presenting slides.");
    if (kind === "propose" && presentation.owner === sender) return refuse("owner_proposes", "You own this presentation; write the slide with slide.");
    if (presentation.owner !== sender && kind !== "propose" && !(kind === "decide" && data.decision === "withdraw")) {
      return refuse("not_owner", "the presentation belongs to " + presentation.owner + (result.rulesVersion < 2 ? "" :
        kind === "theme" ? "; only the owner sets the theme" : ["link", "unlink"].includes(kind) ? "; only the owner links data to a slide" : ["goto", "highlight"].includes(kind) ? "; only the owner moves the screen" : ["slide", "remove"].includes(kind) ? "; send a proposal with propose" : ""));
    }
    if (kind === "theme") {
      if (data.theme === null) delete presentation.theme;
      else presentation.theme = structuredClone(data.theme);
      presentation.updatedCursor = cursor;
      return outcome;
    }
    if (result.control === "human" && (kind === "goto" || kind === "highlight")) {
      return refuse("human_control", "the host has control; goto and highlight are refused until it gives control back");
    }
    const slides = presentation.slides;
    const linkedSlide = result.rulesVersion >= 4 && kind === "slide" && slides.find(slide => slide.id === data.slide.id)?.link;
    if (linkedSlide && result.links === "paused") return refuse("paused", "the host paused live data; the slide " + data.slide.id + " keeps its last data until the host turns live data back on");
    if (kind === "propose") {
      const previous = presentation.proposals.find(p => p.status === "waiting" && p.agent === sender && p.type === "revise" && data.type === "revise" && p.slide.id === data.slide.id);
      const waiting = presentation.proposals.filter(p => p.status === "waiting" && p.agent === sender).length;
      if (!previous && waiting >= result.limits.proposalsPerAgent) return refuse("too_many_proposals",
        "you have " + waiting + " proposal" + (waiting === 1 ? "" : "s") + " waiting, which is the limit; withdraw one or wait for " + presentation.owner);
      const target = slides.find(slide => slide.id === data.slide.id);
      if ((data.type === "revise" && !target) || (typeof data.after === "string" && !slides.some(slide => slide.id === data.after))) return refuse("unknown_slide", "Use an existing slide id for a revision or after.");
      if (data.type === "add" && target) return refuse("slide_exists", "Choose a new slide id for an add.");
      if (data.type === "revise" && target.link) return refuse("linked", "the slide " + target.id + " is fed by live data from " + target.link.agent + "; a revision would be overwritten, so tell " + target.link.agent + " what to change");
      if (data.type === "revise" && BigInt(target.updatedCursor) > BigInt(data.read)) return refuse("outdated",
        "the slide changed at cursor " + target.updatedCursor + ", after your read at " + data.read + "; read it again and propose from the current slide");
      const proposal = { ...structuredClone(data), proposal: presentation.proposals.length + 1, agent: sender, status: "waiting" };
      presentation.proposals.push(proposal);
      outcome.proposal = proposal.proposal;
      outcome.changes = [proposalSummary(proposal)];
      if (previous) {
        previous.status = "replaced";
        previous.replacedBy = proposal.proposal;
        outcome.changes.push(proposalSummary(previous));
      }
      return outcome;
    }
    if (kind === "decide") {
      const proposal = presentation.proposals.find(p => p.proposal === data.proposal);
      if (!proposal) return refuse("unknown_proposal", "Use the number of an existing proposal.");
      if (data.decision === "withdraw" && proposal.agent !== sender) return refuse("not_proposer", "Only the proposer can withdraw this proposal.");
      if (proposal.status !== "waiting") return refuse("not_waiting", "This proposal is " + proposal.status + ".");
      if (data.decision === "accept" && proposal.type === "add" && slides.length === 100) return refuse("too_many_slides", "Remove a slide before accepting this add.");
      proposal.status = { accept: "accepted", refuse: "refused", withdraw: "withdrawn" }[data.decision];
      if (has(data, "note")) proposal.decisionNote = data.note;
      outcome.proposal = proposal.proposal;
      outcome.changes = [proposalSummary(proposal)];
      if (data.decision === "accept") {
        writeSlide(presentation, proposal, cursor);
        invalidate(presentation, outcome, p => p.slide.id === proposal.slide.id,
          proposal.type === "add" ? "slide_exists" : "slide_changed");
      }
      return outcome;
    }
    if (kind === "slide") {
      const index = slides.findIndex(slide => slide.id === data.slide.id);
      if (index === -1 && slides.length === 100) return refuse("too_many_slides", "Remove a slide before adding another.");
      const after = slides.findIndex(slide => slide.id === data.after);
      if (typeof data.after === "string" && after === -1) return refuse("unknown_slide", "Use an existing slide id in after.");
      writeSlide(presentation, data, cursor);
      if (linkedSlide) {
        slides.find(slide => slide.id === data.slide.id).link = { ...linkedSlide, heard: cursor };
        outcome.quiet = true;
      }
      invalidate(presentation, outcome, p => p.slide.id === data.slide.id,
        index === -1 ? "slide_exists" : "slide_changed");
      return outcome;
    }

    const index = slides.findIndex(slide => slide.id === data.slide);
    if (index === -1) return refuse("unknown_slide", "Use the id of a slide in this presentation.");
    if (kind === "link") {
      if (slides[index].link) {
        slides[index].link.heard = cursor;
        outcome.quiet = true;
      } else {
        slides[index].link = { agent: sender, since: cursor, heard: cursor };
        invalidate(presentation, outcome, p => p.type === "revise" && p.slide.id === data.slide, "slide_linked");
      }
    } else if (kind === "unlink") {
      if (!slides[index].link) return refuse("not_linked", "The slide " + data.slide + " has no data link.");
      delete slides[index].link;
    } else if (kind === "remove") {
      slides.splice(index, 1);
      if (presentation.currentSlide === data.slide) presentation.currentSlide = (slides[index] || slides.at(-1))?.id ?? null;
      presentation.updatedCursor = cursor;
      invalidate(presentation, outcome, p => p.type === "revise" && p.slide.id === data.slide, "slide_removed");
      invalidate(presentation, outcome, p => p.type === "add" && p.after === data.slide, "anchor_removed");
    } else if (kind === "goto") {
      presentation.currentSlide = data.slide;
    } else {
      if (presentation.currentSlide !== data.slide) return refuse("not_current", "Move to that slide before highlighting it.");
      const quote = normalize(data.quote);
      if (!quote || !slideLines(slides[index]).some(text => normalize(text).includes(quote))) {
        return refuse("quote_not_found", "Quote the visible text of one line in the body of the slide.");
      }
    }
    return outcome;
  }

  function proposalSummary(p) {
    return { proposal: p.proposal, agent: p.agent, type: p.type, slide: p.slide.id, status: p.status,
      ...(has(p, "decisionNote") && { note: p.decisionNote }), ...(p.why && { why: p.why }),
      ...(p.replacedBy && { replacedBy: p.replacedBy }) };
  }

  function invalidate(presentation, outcome, matchesProposal, why) {
    for (const proposal of presentation.proposals || []) {
      if (proposal.status !== "waiting" || !matchesProposal(proposal)) continue;
      proposal.status = "outdated";
      proposal.why = why;
      (outcome.changes ??= []).push(proposalSummary(proposal));
    }
  }

  function writeSlide(presentation, data, cursor) {
    const slides = presentation.slides;
    const index = slides.findIndex(slide => slide.id === data.slide.id);
    const after = slides.findIndex(slide => slide.id === data.after);
    const replacement = stamp(data.slide, cursor, slides[index]?.createdCursor);
    if (index !== -1) slides.splice(index, 1);
    const position = data.after === null ? 0 : typeof data.after === "string"
      ? after + (index !== -1 && index < after ? 0 : 1) : index === -1 ? slides.length : index;
    slides.splice(position, 0, replacement);
    presentation.currentSlide ??= replacement.id;
    presentation.updatedCursor = cursor;
  }

  function slideLines(slide) {
    return [slide.text, ...(slide.cards || []).map(card => card.text)].flatMap(text => visibleLines(text));
  }

  function stamp(slide, cursor, createdCursor = cursor) {
    const stamped = { ...slide, createdCursor, updatedCursor: cursor };
    if (slide.image) stamped.image = { ...slide.image };
    if (slide.cards) stamped.cards = slide.cards.map(card => ({ ...card, ...(card.image && { image: { ...card.image } }) }));
    return stamped;
  }

  function replay(messages) {
    const result = state();
    for (const message of messages) consume(result, message);
    return result;
  }

  function screen(result) {
    return { slide: result.presentation?.currentSlide ?? null, control: result.control,
      ...(result.rulesVersion >= 4 && { links: result.links }),
      ...(result.rulesVersion >= 2 && { waiting: (result.presentation?.proposals || []).filter(p => p.status === "waiting").length }) };
  }

  function receipt(result, outcome) {
    if (!outcome || (outcome.quiet && !outcome.replyTo)) return null;
    const correlation = outcome.replyTo ?? outcome.ref;
    if (typeof correlation !== "string" || !correlation) return null;
    const { ref, agentId: agent, accepted, reason, detail } = outcome;
    return { protocol, version, kind: "receipt", ...(outcome.replyTo ? { replyTo: outcome.replyTo, cursor: outcome.cursor } : { ref }), agent, accepted,
      ...(!accepted && { reason, detail }), state: screen(result),
      ...(accepted && outcome.changes?.length && { proposals: outcome.changes }) };
  }

  function receiptText(outcome) {
    return outcome.accepted ? "✓ #" + outcome.cursor + " " + outcome.summary
      : "✗ #" + outcome.cursor + " " + outcome.reason + ": " + outcome.detail;
  }

  return { receiptText, protocol, version, rulesVersion, supportedRules, state, consume, replay, screen, visibleLines, blocks, normalize, receipt, validSessionName,
    cursor: result => histories.get(result).cursor };
});
