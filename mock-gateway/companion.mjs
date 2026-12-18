// Generated companions (Pincer's "Generate a companion"): a send in an `agent:<id>:pincer-companion`
// chat runs a mock `image_generate`, ends the run, then posts the sheet in a later completion message,
// like upstream's background image tasks (src/agents/tools/media-generate-background-completion.ts).
// A message containing "no image" answers in text without the tool, like an agent with no image model.
import { encodePng } from './png.mjs';
import { addSessionArtifact } from './sessions-files.mjs';
import { broadcastSessionChanged, broadcastSessionMessage, markRunEnded, updateSessionRow } from './session-list.mjs';
import { broadcast, imageBlock, makeMessage, nowMs, shortId, textBlock, toolCallBlock } from './util.mjs';

export function isCompanionChat(key) {
  return typeof key === 'string' && key.endsWith(':pincer-companion');
}

function endRun(state, run, row, sessionKey, finalMessage) {
  broadcast(state, 'chat', { runId: run.runId, sessionKey, seq: ++run.seq, state: 'final', message: finalMessage });
  broadcast(state, 'agent', { runId: run.runId, sessionKey, seq: ++run.seq, stream: 'lifecycle', data: { phase: 'end' } });
  row.hasActiveRun = false;
  row.activeRunIds = row.activeRunIds.filter((id) => id !== run.runId);
  row.status = 'idle';
  markRunEnded(row);
  updateSessionRow(row, { lastActivityAt: nowMs() });
  broadcastSessionChanged(state, sessionKey, 'run-finished', row);
  run.finished = true;
  state.activeRuns.delete(run.runId);
}

export async function simulateCompanionRun(state, run, sessionKey, row, text) {
  const transcript = state.transcripts.get(sessionKey);
  run.startedAt = nowMs();
  broadcast(state, 'agent', { runId: run.runId, sessionKey, seq: ++run.seq, stream: 'lifecycle', data: { phase: 'start', startedAt: run.startedAt } });
  if (/\bno image\b/i.test(text)) {
    const reply = makeMessage('assistant', [textBlock("I don't have an image generation model set up, so I can't draw that.")], { openclaw: { runId: run.runId } });
    transcript.push(reply);
    broadcastSessionMessage(state, sessionKey, reply, transcript.length);
    return endRun(state, run, row, sessionKey, reply);
  }
  const callId = shortId('call_');
  const args = { prompt: '…', size: '1536x1024', background: 'transparent', outputFormat: 'png', count: 1 };
  broadcast(state, 'agent', { runId: run.runId, sessionKey, seq: ++run.seq, stream: 'tool', data: { phase: 'start', name: 'image_generate', toolCallId: callId, args } });
  const started = 'Started a background image task. The image will arrive in a follow-up message.';
  broadcast(state, 'agent', { runId: run.runId, sessionKey, seq: ++run.seq, stream: 'tool', data: { phase: 'result', name: 'image_generate', toolCallId: callId, isError: false, result: started } });
  const call = makeMessage('assistant', [toolCallBlock(callId, 'image_generate', args)], { openclaw: { runId: run.runId } });
  const result = makeMessage('toolResult', [textBlock(started)], { openclaw: { runId: run.runId }, extra: { toolCallId: callId, toolName: 'image_generate', isError: false } });
  const reply = makeMessage('assistant', [textBlock('Generating your companion sheet now.')], { openclaw: { runId: run.runId } });
  transcript.push(call, result, reply);
  broadcastSessionMessage(state, sessionKey, reply, transcript.length);
  endRun(state, run, row, sessionKey, reply);

  // The completion turn: a new run that sends the image.
  setTimeout(() => {
    if (!state.sessions.has(sessionKey)) return;
    const artifactId = shortId('artifact_');
    const data = companionSheetPng(hash(text + run.runId));
    state.artifacts.set(artifactId, { artifactId, mimeType: 'image/png', data });
    const message = makeMessage('assistant', [textBlock("Here's your companion sheet."), { ...imageBlock(artifactId, 'pincer-companion.png'), width: 1536, height: 1024 }]);
    transcript.push(message);
    addSessionArtifact(state, {
      id: artifactId, type: 'image', title: 'pincer-companion.png', mimeType: 'image/png', sizeBytes: data.length,
      sessionKey, messageSeq: transcript.length, role: 'assistant', download: { mode: 'bytes' }, content: data,
    });
    const completionRun = shortId('run_');
    broadcastSessionMessage(state, sessionKey, message, transcript.length);
    broadcast(state, 'chat', { runId: completionRun, sessionKey, seq: 1, state: 'final', message });
    row.lastMessagePreview = "Here's your companion sheet.";
    updateSessionRow(row, { lastActivityAt: nowMs() });
    broadcastSessionChanged(state, sessionKey, 'message', row);
  }, 600).unref?.();
}

function hash(text) {
  let h = 2166136261;
  for (const ch of text) h = Math.imul(h ^ ch.codePointAt(0), 16777619) >>> 0;
  return h;
}

/** A 1536×1024 4×2 sheet on flat white: one round critter per cell, eyes shut in the blink cell (2). */
export function companionSheetPng(seed) {
  const width = 1536, height = 1024, cellW = width / 4, cellH = height / 2;
  const hue = seed % 360;
  const body = hsv(hue, 0.45, 0.92), outline = hsv(hue, 0.6, 0.45), ink = [38, 30, 30];
  const raw = Buffer.alloc((width * 4 + 1) * height, 255);
  for (let y = 0; y < height; y++) raw[y * (width * 4 + 1)] = 0;
  const set = (x, y, [r, g, b]) => {
    const i = y * (width * 4 + 1) + 1 + x * 4;
    raw[i] = r; raw[i + 1] = g; raw[i + 2] = b; raw[i + 3] = 255;
  };
  for (let cell = 0; cell < 8; cell++) {
    const cx = cellW * ((cell % 4) + 0.5), cy = cellH * (Math.floor(cell / 4) + 0.55);
    for (let y = Math.floor(cy - 130); y < cy + 130; y++) {
      for (let x = Math.floor(cx - 130); x < cx + 130; x++) {
        const d = Math.hypot((x - cx) / 120, (y - cy) / 110);
        if (d > 1.08) continue;
        let color = d > 1 ? outline : body;
        for (const side of [-1, 1]) {
          const ex = cx + side * 45, ey = cy - 25;
          if (cell === 1) {
            if (Math.abs(y - ey) < 4 && Math.abs(x - ex) < 20) color = ink;
          } else {
            const e = Math.hypot((x - ex) / 22, (y - ey) / 20);
            if (e < 1) color = Math.hypot(x - ex, y - ey - 4) < 9 ? ink : [255, 255, 255];
          }
        }
        if (Math.abs(y - (cy + 40)) < 4 && Math.abs(x - cx) < (cell === 3 ? 22 : 12)) color = ink;
        set(x, y, color);
      }
    }
  }
  return encodePng(width, height, 6, raw);
}

function hsv(h, s, v) {
  const f = (n) => {
    const k = (n + h / 60) % 6;
    return Math.round(255 * (v - v * s * Math.max(0, Math.min(k, 4 - k, 1))));
  };
  return [f(5), f(3), f(1)];
}
