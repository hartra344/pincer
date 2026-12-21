import { startServer } from './server.mjs';

// Ordered: the first sections share one server and later ones depend on the state they leave behind.
const SECTIONS = [
  'chat',
  'work-context',
  'file-edits',
  'tool-cards',
  'link-preview',
  'browser',
  'portals',
  'send-hooks',
  'replies',
  'reaction-level',
  'reactions',
  'webpush',
  'approvals',
  'questions',
  'config',
  'cron',
  'scope-upgrade',
  'exec-approvals',
  'context-usage',
  'approval-history',
  'logs',
  'exec-approvals-variants',
  'usage',
  'tts',
  'tts-setup',
  'tts-keys',
  'channel-pairing',
  'health',
  'setup',
  'outbox',
  'channels',
  'agents',
  'subagents',
  'devices',
  'nodes',
  'skills',
  'mcp',
  'first-run',
  'sessions',
  'thinking-level',
  'message-subscriptions',
  'large-media',
  'sessions-files',
  'companion',
  'shared-helpers',
];

const server = await startServer({ host: '127.0.0.1', port: 0, pairing: 'auto', mockToken: 'dev-token' });
try {
  const ctx = { server };
  for (const name of SECTIONS) {
    await (await import(`./selftest/${name}.mjs`)).run(ctx);
  }
  console.log('PASS');
} finally {
  await server.close();
}
