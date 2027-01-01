// What a session that answers from the app may reach on this computer.
//
// A message written on the phone starts an agent here, so whoever can write in a chat steers a program on this computer. Only the person the
// chat belongs to can (chat_say compares auth.uid()), and the session is fenced for the case that something it reads on the web misleads it:
//   files     its own folder, nothing else: --restricted confines the file tools, and the block below covers the shell
//   shell     inside the operating system's sandbox, without network, and with no way to ask for a run outside it; besides its folder it can
//             read one more, a Python with packages for PDFs, spreadsheets and drawings (home/python, made by hand: README.md)
//   web       search and page reading, not the pages of this computer or its network
//   the car   rows and photos through tools.mjs, which holds the key; the session never sees one
//   settings  none of the person's own: no hooks, skills, servers, notes or permissions of their other sessions
// Checked against a running session by `node scripts/agent-chats/try-fence.mjs`; run it again after an update of Claude Code.
export const MODEL = 'claude-opus-5-6';
export const BUILT_IN = ['Read', 'Write', 'Edit', 'Glob', 'Grep', 'Bash', 'WebSearch', 'WebFetch', 'TodoWrite'];
const HERE = ['localhost', '*.localhost', '*.local', '127.0.0.1', '0.0.0.0', '[::1]', '10.*', '192.168.*', '169.254.*'];

export const settings = ({ python, builtIn = BUILT_IN } = {}) => ({
  permissions: {
    blockReadsOutsideWorkingDirectories: true,
    allow: [...builtIn.filter((t) => t !== 'Bash'), 'mcp__car'],
    deny: HERE.map((h) => `WebFetch(domain:${h})`),
  },
  sandbox: {
    enabled: true, failIfUnavailable: true, autoAllowBashIfSandboxed: true, allowUnsandboxedCommands: false,
    network: { allowedDomains: [], deniedDomains: ['*'] },
    ...(python ? { filesystem: { allowRead: [python] } } : {}),
  },
});

// The environment of the session: what a program needs to run, and none of the keys this process may hold.
const PASSED = ['HOME', 'USER', 'LOGNAME', 'SHELL', 'LANG', 'LC_ALL', 'TMPDIR', 'TERM'];
export const environment = (env = process.env, { python } = {}) => ({
  ...Object.fromEntries(PASSED.filter((k) => env[k]).map((k) => [k, env[k]])),
  PATH: `${python ? `${python}/bin:` : ''}${env.HOME}/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin`,
  DISABLE_AUTOUPDATER: '1',
});

// started: the session exists already and is taken up again. builtIn: the program's own tools it gets; the marble gets none, because its queries
// reach all a person may read, and nothing that reads the web or runs a command should stand beside them.
export const args = ({ session, started, brief, tools, python, model = MODEL, builtIn = BUILT_IN, effort = 'high' }) => [
  '-p', '--restricted', '--strict-mcp-config', '--setting-sources', '', '--no-chrome',
  '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose',
  '--model', model, '--effort', effort, started ? '--resume' : '--session-id', session,
  '--autocompact', '200000',  // a chat goes on for weeks; without this every message would cost its whole past again
  '--tools', builtIn.join(','), '--permission-mode', 'dontAsk', '--permission-prompts', 'none',
  '--settings', JSON.stringify(settings({ python, builtIn })),
  '--mcp-config', JSON.stringify({ mcpServers: { car: { type: 'http', url: tools.url, headers: { Authorization: `Bearer ${tools.token}` } } } }),
  '--append-system-prompt', brief,
];
