import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { connectClient } from './helpers.mjs';

// Generated companions: sessions.create with an explicit key, the mock image_generate's background
// completion message, its artifact, and the no-image-model reply.
export async function run(ctx) {
  const { url, device, deviceToken } = ctx;
  const client = await connectClient(url, device, deviceToken, true);
  const key = 'agent:main:pincer-companion';
  const created = await client.send('sessions.create', { key, agentId: 'main', label: 'Companion sheets' });
  assert.equal(created.key, key);
  const again = await client.send('sessions.create', { key, agentId: 'main' });
  assert.equal(again.sessionId, created.sessionId, 'an existing key is answered again, not reset');

  // Listen first, by content: the run's events can arrive in the same task as chat.send's response.
  const hasImage = (p) => p.message?.content?.some((b) => b.type === 'image');
  const finalP = client.waitEvent('chat', (p) => p.sessionKey === key && p.state === 'final' && !hasImage(p), 10_000);
  const completionP = client.waitEvent('chat', (p) => p.sessionKey === key && p.state === 'final' && hasImage(p), 10_000);
  const sent = await client.send('chat.send', { sessionKey: key, message: 'a teal octopus', idempotencyKey: `idem_${crypto.randomUUID()}` });
  const final = await finalP;
  assert.equal(final.runId, sent.runId);
  const completion = await completionP;
  assert.notEqual(completion.runId, sent.runId, 'the image comes in a later completion turn');
  const image = completion.message.content.find((b) => b.type === 'image');
  assert.ok(image?.artifactId, 'the completion message carries the sheet');
  const listed = await client.send('artifacts.list', { sessionKey: key, messageRole: 'assistant' });
  assert.ok(listed.artifacts.some((a) => a.id === image.artifactId && a.type === 'image'));
  const download = await client.send('artifacts.download', { sessionKey: key, artifactId: image.artifactId });
  assert.equal(Buffer.from(download.data, 'base64').subarray(1, 4).toString('ascii'), 'PNG');
  const history = await client.send('chat.history', { sessionKey: key });
  assert.ok(history.messages.some((m) => m.content?.some((b) => b.type === 'toolCall' && b.name === 'image_generate')));

  const replyP = client.waitEvent('chat', (p) => p.sessionKey === key && p.state === 'final'
    && /image generation model/.test(p.message?.content?.[0]?.text ?? ''), 10_000);
  const none = await client.send('chat.send', { sessionKey: key, message: 'no image please', idempotencyKey: `idem_${crypto.randomUUID()}` });
  const reply = await replyP;
  assert.equal(reply.runId, none.runId);
  assert.match(reply.message.content[0].text, /image generation model/);
  client.ws.close();
}
