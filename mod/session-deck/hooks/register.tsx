import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { Agent, Ask, AskQuestion, Status } from '../types'

const PANE = 'session-deck'
const TITLE = 'Claude Deck'
const PREFIX = 'agent:'
const BEAT_MS = 15_000 // each session says "still here" this often
const POLL_MS = 2_000 // the pane re-reads the deck this often
const GONE_MS = 60_000 // no word for this long: the session closed
const ASK_WAIT_S = 90 // how long a permission prompt waits for an answer from Claude Deck
const SAY_MS = 1_500 // how often this chat looks for messages sent from the deck's talk panel or the phone page
const SAY_MAX_AGE = 120_000 // words older than this are dropped, not sent late

const ORANGE = '#FF6A1A'
const INK = '#1b1b18'
const GRAY = '#7A776F'

// Every session writes its own card to the store all sessions share;
// this atom is what this session's pane draws.
const agents = atom({ plugin: 'session-deck', key: 'agents' } as const, [], {
  shape: 'agents-1',
})
// This session's own card, drawn as the header band above its prompt.
const card = atom({ plugin: 'session-deck', key: 'card' } as const, null, {
  shape: 'card-1',
})

// The fields a drawing shows: a heartbeat alone changes none of them.
function shownOf(a: Agent): string {
  return JSON.stringify([a.id, a.label, a.status, a.activity, a.model, a.contextPct, a.costUsd])
}

// The Claude Code mascot in quarter blocks, 9 columns wide.
const CRITTER = [' ▐▛███▜▌ ', '▝▜█████▛▘', '  ▘▘ ▝▝  ']
// One hat per folder, so a project's sessions look alike.
const HATS = [
  '  ▄███▄  ', // hard hat
  '  ▄███▄▄▄', // cap
  '  ▙▟▙▟▙  ', // crown
  '    ▟▙   ', // wizard
  '  ━━╋━━  ', // propeller
  ' ╭─────╮ ', // headphones
  '  ▀▀▀▀▀▜ ', // bandana
  ' ▁▄███▄▁ ', // cowboy
]
const HAT_COLORS = ['#E8A33D', '#5AA9E6', '#7BC67E', '#C77DFF', '#FF6B6B', '#4ECDC4', '#F7D046', '#9AA5B1']

const ORDER: Record<Status, number> = { needs: 0, working: 1, done: 2, idle: 3 }

// Each chat's name bar gets its own color, so split-view columns read apart.
// Only the bar: the chat itself keeps the app's look.
const CHAT_COLORS = [
  { name: 'Blue', hue: 210 },
  { name: 'Green', hue: 140 },
  { name: 'Purple', hue: 270 },
  { name: 'Amber', hue: 35 },
  { name: 'Teal', hue: 175 },
  { name: 'Pink', hue: 330 },
  { name: 'Indigo', hue: 235 },
  { name: 'Lime', hue: 95 },
] as const
type ChatColor = (typeof CHAT_COLORS)[number]

function hsl(hue: number, s: number, l: number): string {
  const sat = s / 100
  const lit = l / 100
  const k = (n: number) => (n + hue / 30) % 12
  const a = sat * Math.min(lit, 1 - lit)
  const f = (n: number) => lit - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)))
  return '#' + [f(0), f(8), f(4)].map(x => Math.round(x * 255).toString(16).padStart(2, '0')).join('')
}

// This session's card. A reload starts it over; session.start rebuilds it.
let me: Agent | undefined

function hash(text: string): number {
  let h = 0
  for (const ch of text) h = (h * 31 + ch.charCodeAt(0)) >>> 0
  return h
}

function baseName(path: string): string {
  const parts = path.split(/[\\/]/).filter(Boolean)
  return parts[parts.length - 1] ?? path
}

function cut(text: string, max: number): string {
  const flat = text.replace(/\s+/g, ' ').trim()
  return flat.length > max ? flat.slice(0, max - 1) + '…' : flat
}

function prettyModel(id: string): string {
  // claude-opus-5-5 -> opus 5.5
  const m = id.replace(/^claude-/, '').match(/^([a-z]+)-(\d+)(?:-(\d+))?/)
  return m ? `${m[1]} ${m[2]}${m[3] ? '.' + m[3] : ''}` : id
}

function verb(tool: string): string {
  if (/^(Read|NotebookRead)$/.test(tool)) return 'reading'
  if (/^(Edit|Write|NotebookEdit|MultiEdit)$/.test(tool)) return 'editing'
  if (/^(Bash|PowerShell)$/.test(tool)) return 'running a command'
  if (/^(Grep|Glob)$/.test(tool)) return 'searching'
  if (/^(WebFetch|WebSearch)$/.test(tool) || tool.includes('Browser')) return 'browsing'
  if (tool === 'Agent' || tool === 'Task') return 'delegating'
  if (tool === 'Skill') return 'loading a skill'
  if (tool.startsWith('mcp__')) return 'using ' + cut(tool.split('__')[1] ?? 'a tool', 18)
  return 'using ' + tool
}

function bar(pct: number, width = 10): string {
  const full = Math.max(0, Math.min(width, Math.round((pct / 100) * width)))
  return '▰'.repeat(full) + '▱'.repeat(width - full)
}

// Refresh this session's numbers and write its card.
async function publish($: EngineInterface, patch: Partial<Agent>) {
  if (!me) return
  const now = await $.clock.now()
  let { contextPct, costUsd, model } = me
  try {
    const usage = await $.session.usage()
    const ctx = usage.context
    contextPct = Math.round(ctx.percent ?? (ctx.tokens && ctx.window ? (ctx.tokens / ctx.window) * 100 : 0))
    costUsd = usage.cost?.usd ?? costUsd
    model = prettyModel(await $.session.model())
  } catch {
    // keep the last numbers
  }
  // "Mark checked" (the deck pane or the floating window) writes the card in
  // the store; keep it, or this session's next heartbeat would undo it.
  if (me.status === 'done' && !patch.status) {
    const stored = (await $.store.get(PREFIX + me.id).catch(() => undefined)) as Agent | undefined
    if (stored && stored.status === 'idle' && stored.activity === 'checked') {
      me = { ...me, status: 'idle', activity: 'checked' }
    }
  }
  const before = shownOf(me)
  const since = patch.status && patch.status !== me.status ? now : (me.since ?? me.startedAt)
  me = { ...me, contextPct, costUsd, model, ...patch, since, updatedAt: now }
  await $.store.set(PREFIX + me.id, me)
  const mine = me
  if (shownOf(mine) !== before || (await read($, card)) === null) await update($, card, () => mine)
}

// Read every session's card; drop the ones that went quiet.
async function poll($: EngineInterface) {
  const now = await $.clock.now()
  const list: Agent[] = []
  for (const key of await $.store.keys()) {
    if (!key.startsWith(PREFIX)) continue
    const one = (await $.store.get(key)) as Agent | undefined
    if (!one) continue
    if (now - one.updatedAt > GONE_MS) {
      await $.store.delete(key)
      continue
    }
    list.push(one)
  }
  list.sort((a, b) => ORDER[a.status] - ORDER[b.status] || a.startedAt - b.startedAt)
  const was = await read($, agents)
  // Redraw only when something shown changed, not on every heartbeat.
  const shown = (l: readonly Agent[]) =>
    JSON.stringify(l.map(a => [a.id, a.label, a.status, a.activity, a.model, a.contextPct, a.costUsd]))
  if (shown(was) !== shown(list)) await update($, agents, () => list)
}

const ENGINE_MODE = { plugin: 'engine', key: 'mode' } as const

async function needsYou($: EngineInterface, why: string, ask?: Ask) {
  if (!me) return
  const already = me.status === 'needs'
  await publish($, ask ? { status: 'needs', activity: why, ask } : { status: 'needs', activity: why })
  if (already) return
  const text = `${me.label}: ${why}`
  const sent = await $.ui
    .notify(text, { title: 'Claude Deck: needs you', key: 'deck-' + me.id })
    .catch(() => ({ isSent: false }))
  if (!sent.isSent) $.ui.toast(text)
}

// Answering from Claude Deck (user's OK, 2026-12-03). The deck answers a
// prompt by writing answers/<ask id>.json when the person clicks; a small
// waiter (bin/wait-answer.ps1) sits until that file shows up, the time runs
// out, or right away when the deck is not running. A hook may only spend
// 10 s of its own, but that budget stands still while the waiter runs.
type DeckAnswer = { askId: string; choice?: 'yes' | 'always' | 'no'; answers?: Record<string, string> }

async function waitForDeck($: EngineInterface, id: string): Promise<DeckAnswer | null> {
  try {
    const r = await $.process.run(
      ['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
        '-File', `${$.plugin.root}/bin/wait-answer.ps1`, '-Id', id, '-Seconds', String(ASK_WAIT_S)],
      { timeoutMs: (ASK_WAIT_S + 20) * 1000 },
    )
    if (r.exitCode !== 0 || !r.stdout.trim()) return null
    const ans = JSON.parse(r.stdout.trim()) as DeckAnswer
    return ans && ans.askId === id ? ans : null
  } catch {
    return null
  }
}

async function newAskId($: EngineInterface): Promise<string> {
  return (await $.clock.now()).toString(36) + '-' + Math.random().toString(36).slice(2, 10)
}

// What a permission is for, in a line the deck can show.
function detailOf(input: unknown): { detail: string; description?: string } {
  const i = (input ?? {}) as Record<string, unknown>
  const description = typeof i.description === 'string' ? i.description : undefined
  for (const k of ['command', 'file_path', 'notebook_path', 'url', 'query', 'pattern', 'path']) {
    if (typeof i[k] === 'string') return { detail: cut(i[k] as string, 400), description }
  }
  return { detail: cut(JSON.stringify(i), 400), description }
}

// What "yes, and don't ask again" would allow, from the app's own suggestions,
// so the deck's button says exactly that and nothing wider.
type Suggestion = { type: string; rules?: { toolName: string; ruleContent?: string }[]; directories?: string[]; mode?: string }
function alwaysOf(s: readonly Suggestion[] | undefined): string | undefined {
  const parts: string[] = []
  for (const u of s ?? []) {
    if (u.type === 'addRules' || u.type === 'replaceRules') {
      for (const r of u.rules ?? []) parts.push(r.ruleContent ? `${r.toolName}(${r.ruleContent})` : r.toolName)
    } else if (u.type === 'addDirectories') parts.push(...(u.directories ?? []))
    else if (u.type === 'setMode' && u.mode) parts.push(`${u.mode} mode`)
  }
  return parts.length ? cut(parts.join(', '), 160) : undefined
}

// The deck stopped waiting: its card says to answer in the chat.
async function closeAsk($: EngineInterface, ask: Ask) {
  if (me?.ask?.id === ask.id) await publish($, { ask: { ...ask, open: false } }).catch(() => {})
}

type QuestionInput = { questions?: { question: string; header?: string; multiSelect?: boolean; options?: { label: string; description?: string }[] }[] }

// A question shows the app's own form at once and waits on the deck beside
// it: whichever answer comes first is the answer; a deck answer closes the form.
async function askQuestion(
  $: EngineInterface,
  e: QuestionInput,
  run: () => Promise<unknown>,
): Promise<unknown> {
  const questions: AskQuestion[] = (e.questions ?? []).map(q => ({
    question: q.question,
    header: q.header,
    multiSelect: !!q.multiSelect,
    options: (q.options ?? []).map(o => ({ label: o.label, description: o.description })),
  }))
  const ask: Ask = {
    id: await newAskId($),
    kind: 'question',
    tool: 'AskUserQuestion',
    detail: questions[0]?.question ?? '',
    cwd: await $.session.cwd(),
    canAlways: false,
    questions,
    askedAt: await $.clock.now(),
    open: true,
  }
  await needsYou($, 'asking you a question', ask).catch(() => {})
  const inApp = run().then(r => ({ deck: false as const, r }))
  inApp.catch(() => {})
  const fromDeck = waitForDeck($, ask.id).then(a => ({ deck: true as const, a }))
  const first = await Promise.race([inApp, fromDeck])
  if (first.deck && first.a?.answers) {
    await publish($, { status: 'working', activity: 'thinking', ask: null }).catch(() => {})
    return { result: { questions: e.questions ?? [], answers: first.a.answers } }
  }
  if (first.deck) await closeAsk($, ask)
  const answered = first.deck ? await inApp : first
  await publish($, { status: 'working', activity: 'thinking', ask: null }).catch(() => {})
  return answered.r
}

// Talking to a chat from Claude Deck: the person types in the deck's talk panel
// (or on the phone page), picks this chat and presses send. Each send is its own
// file, %USERPROFILE%\.claude\claude-deck\say\<session id>.<ms>-<rand>.json, so two
// quick sends queue instead of overwriting (2026-12-14); the old single file
// <session id>.json is still read. This chat sends the oldest one as the person's
// prompt; nothing is sent without that press.
let sayDir: string | undefined
let saying = false
let lastSay = ''

async function findSayDir($: EngineInterface): Promise<string | undefined> {
  // Both copies of this mod live under the user's folder (C:\Users\<name>\...).
  const m = /^([A-Za-z]:[\\/]Users[\\/][^\\/]+)/i.exec($.plugin.root)
  if (m?.[1]) return `${m[1].replace(/\\/g, '/')}/.claude/claude-deck/say`
  try {
    const r = await $.process.run(['cmd.exe', '/d', '/c', 'echo %USERPROFILE%'], { timeoutMs: 5000 })
    const home = r.stdout.trim()
    return home && !home.includes('%') ? `${home.replace(/\\/g, '/')}/.claude/claude-deck/say` : undefined
  } catch {
    return undefined
  }
}

async function checkSay($: EngineInterface) {
  if (!me || !sayDir || saying) return
  saying = true
  try {
    // Oldest waiting message first: queued names sort by their time stamp, the old single file comes after.
    const mine = (await $.fs.list(sayDir))
      .filter((e) => e.kind === 'file' && e.size > 0 && e.name.endsWith('.json') && e.name.startsWith(me.id + '.'))
      .map((e) => e.name)
      .sort()
    if (!mine.length) return
    const file = `${sayDir}/${mine[0]}`
    const raw = String(await $.fs.read(file)).replace(/^\uFEFF/, '').trim()
    if (!raw) return
    // $.fs has no remove here: blank the file to mark it taken (the deck deletes blank ones later).
    await $.fs.write(file, '')
    const msg = JSON.parse(raw) as { n?: unknown; text?: unknown; at?: unknown }
    const n = typeof msg.n === 'string' ? msg.n : ''
    const text = typeof msg.text === 'string' ? msg.text.trim() : ''
    const at = typeof msg.at === 'number' ? msg.at : 0
    if (!n || n === lastSay || !text || text.length > 4000 || (await $.clock.now()) - at > SAY_MAX_AGE) return
    lastSay = n
    void $.prompt.submit({ text, asUser: true }).catch(() => {})
  } catch {
    // A bad file is dropped; the next one still goes.
  } finally {
    saying = false
  }
}

async function markChecked($: EngineInterface, id: string) {
  const one = (await $.store.get(PREFIX + id)) as Agent | undefined
  if (one && one.status === 'done') {
    await $.store.set(PREFIX + id, { ...one, status: 'idle', activity: 'checked' })
  }
  if (me && me.id === id && me.status === 'done') me = { ...me, status: 'idle', activity: 'checked' }
  await poll($)
}

async function start($: EngineInterface) {
  const id = await $.session.id()
  const cwd = await $.session.cwd()
  const now = await $.clock.now()
  const kept = (await $.store.get(PREFIX + id)) as Agent | undefined
  // A label starting with "<" came from a 0.1.0 bug that named cards after system notices.
  const fixed = kept && kept.label.startsWith('<') ? { ...kept, label: kept.folder } : kept
  // Two looks were tried and dropped on 2026-12-03, each set with
  // $.theme.set: the full tint (cards with a hue and no v) and the glow
  // backdrop (v 2). A card from either clears that theme once.
  if (fixed && typeof fixed.hue === 'number' && fixed.v !== 3) {
    await $.theme.clear()
  }
  // Keep this chat's bar color; else take the first one no live chat wears.
  const taken = new Set<number>()
  for (const key of await $.store.keys()) {
    if (!key.startsWith(PREFIX) || key === PREFIX + id) continue
    const one = (await $.store.get(key)) as Agent | undefined
    if (one && (one.v ?? 0) >= 2 && typeof one.hue === 'number' && now - one.updatedAt <= GONE_MS) taken.add(one.hue)
  }
  const pick: ChatColor =
    ((fixed?.v ?? 0) >= 2 ? CHAT_COLORS.find(c => c.hue === fixed?.hue) : undefined) ??
    CHAT_COLORS.find(c => !taken.has(c.hue)) ??
    CHAT_COLORS[hash(id) % CHAT_COLORS.length] ??
    CHAT_COLORS[0]
  const base: Agent = fixed ?? {
    id,
    label: baseName(cwd),
    folder: baseName(cwd),
    status: 'idle',
    activity: 'waiting for a prompt',
    model: '',
    contextPct: 0,
    costUsd: 0,
    startedAt: now,
    updatedAt: now,
  }
  me = { ...base, hue: pick.hue, color: pick.name, v: 3, ask: null }
  await publish($, {})
  $.clock.every(BEAT_MS, () => void publish($, {}))
  $.clock.every(POLL_MS, () => void poll($))
  sayDir = await findSayDir($)
  $.clock.every(SAY_MS, () => void checkSay($))
  await poll($)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await start($)
    // The pane opens on /deck only: the floating window (ClaudeDeck.ps1) is the
    // everyday view, and a pane in every chat crowded split view.
    await $.command.register({ name: 'deck', description: 'Open Claude Deck: every running Claude session at a glance' })
    return next(e)
  })

  on('command.run', { command: 'deck' }, async $ => {
    await $.ui.open({ id: PANE, title: TITLE })
    return { text: 'Claude Deck opened.' }
  })

  on('prompt.submit', async ($, e, next) => {
    if (me) {
      // Name the card after the first thing the person asked in it
      // (not a system notice, which arrives wrapped in <tags>).
      const asked = e.text && !e.text.trimStart().startsWith('<')
      const label = me.label === me.folder && asked ? cut(e.text, 28) : me.label
      await publish($, { label, status: 'working', activity: 'thinking' }).catch(() => {})
    }
    return next(e)
  })

  on('tool.call', async ($, e, next) => {
    if (e.tool === 'AskUserQuestion' && me && !e.agentId) {
      return (await askQuestion($, e as QuestionInput, () => next(e))) as Awaited<ReturnType<typeof next>>
    }
    await publish($, { status: 'working', activity: verb(e.tool) }).catch(() => {})
    const ran = await next(e)
    // Answered in the app: the deck's card goes.
    if (me?.status === 'needs' || me?.ask) await publish($, { status: 'working', activity: 'thinking', ask: null }).catch(() => {})
    return ran
  })

  // A permission prompt waits up to ASK_WAIT_S for an answer from the deck,
  // then (or at once, with no deck running) the app asks as it always does.
  // "Don't ask again" adds exactly the rules the app itself suggests.
  on('classic.PermissionRequest', async ($, e, next) => {
    const short = cut(e.tool_name.replace(/^mcp__[^_]+__/, ''), 24)
    if (!me || e.tool_name === 'AskUserQuestion') return next(e)
    const ask: Ask = {
      id: await newAskId($),
      kind: 'permission',
      tool: short,
      ...detailOf(e.tool_input),
      cwd: e.cwd,
      canAlways: (e.permission_suggestions?.length ?? 0) > 0,
      always: alwaysOf(e.permission_suggestions),
      askedAt: await $.clock.now(),
      open: true,
    }
    await needsYou($, 'wants to use ' + short, ask).catch(() => {})
    const ans = await waitForDeck($, ask.id)
    if (!ans || !ans.choice || me?.ask?.id !== ask.id) {
      await closeAsk($, ask)
      return next(e)
    }
    await publish($, { status: 'working', activity: verb(e.tool_name), ask: null }).catch(() => {})
    if (ans.choice === 'yes') return { decision: { behavior: 'allow' } }
    if (ans.choice === 'always') {
      return { decision: { behavior: 'allow', updatedPermissions: e.permission_suggestions ?? [] } }
    }
    return { decision: { behavior: 'deny', message: 'The user said no from Claude Deck.' } }
  })

  // The organization's security plugin (cc-plugin-sec-default, seen 2026-12-03)
  // sends classic.PermissionRequest and classic.Notification past every
  // person's mod, so the two hooks around this one never run here. tool.check
  // still hears the engine's verdict: an "ask" outside auto, dontAsk and bypass
  // means the app is about to show its own permission dialog. The deck shows
  // that chat as needs-you with the command, read only: the verdict goes on
  // unchanged and the answer stays in the app, as that plugin decides.
  on('tool.check', async ($, e, next) => {
    const verdict = await next(e)
    if (!me || !e.tool_use_id || verdict?.decision !== 'ask' || e.tool === 'AskUserQuestion') return verdict
    try {
      // The engine's own value; this mod's contract types $.state for its own keys only.
      const mode = ((await $.state.get(ENGINE_MODE as never)) as { value?: unknown } | undefined)?.value
      if (mode === 'auto' || mode === 'dontAsk' || mode === 'bypassPermissions') return verdict
      const short = cut(e.tool.replace(/^mcp__[^_]+__/, ''), 24)
      const ask: Ask = {
        id: await newAskId($),
        kind: 'permission',
        tool: short,
        ...detailOf(e.input),
        cwd: await $.session.cwd(),
        canAlways: false,
        askedAt: await $.clock.now(),
        open: false,
        chatOnly: true,
      }
      await needsYou($, 'wants to use ' + short, ask)
    } catch {}
    return verdict
  })

  on('classic.Notification', async ($, e, next) => {
    if (/permission/i.test(e.notification_type)) await needsYou($, cut(e.message, 40)).catch(() => {})
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    const done = await next(e)
    if (!e.agentId) await publish($, { status: 'done', activity: 'finished, not checked', ask: null }).catch(() => {})
    return done
  })

  on('session.end', async ($, e, next) => {
    if (me) await $.store.delete(PREFIX + me.id)
    return next(e)
  })

  // Header band removed 2026-12-03 (user request); backup: register.tsx.bak-2026-12-03-with-band

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button } = $.ui.resolve(e)
    const list = await read($, agents)
    const self = await $.session.id()
    const count = (s: Status) => list.filter(a => a.status === s).length

    return (
      <Box flexDirection="column" gap={1}>
        <Text dimColor>
          {count('needs')} need you · {count('working')} working · {count('done')} done · {list.length} total
        </Text>
        {list.length === 0 && (
          <Text dimColor>No sessions yet. A session shows up here once it starts with the deck on.</Text>
        )}
        <Box flexDirection="row" flexWrap="wrap" gap={1}>
          {list.map(a => {
            const needs = a.status === 'needs'
            const live = a.status === 'working' || needs
            const ink = needs ? INK : live || a.status === 'done' ? ORANGE : GRAY
            const look = hash(a.folder) // not `h`: JSX compiles to h()
            return (
              <Box
                key={a.id}
                flexDirection="column"
                width={26}
                paddingX={1}
                borderStyle="round"
                borderColor={a.status === 'idle' ? GRAY : ORANGE}
                backgroundColor={needs ? ORANGE : undefined}
              >
                <Text mono color={needs ? INK : HAT_COLORS[look % HAT_COLORS.length]}>
                  {HATS[look % HATS.length]}
                </Text>
                {CRITTER.map(line => (
                  <Text mono color={ink}>
                    {line}
                  </Text>
                ))}
                <Text bold color={needs ? INK : undefined}>
                  {cut(a.label, 22)}
                  {a.id === self ? ' (here)' : ''}
                </Text>
                <Text dimColor={!needs} color={needs ? INK : undefined}>
                  {cut(a.folder, 22)}
                </Text>
                <Text bold={live} color={needs ? INK : a.status === 'idle' ? GRAY : ORANGE}>
                  {needs ? 'NEEDS YOU: ' : a.status === 'working' ? '● ' : a.status === 'done' ? '✓ ' : '○ '}
                  {cut(a.activity, needs ? 12 : 20)}
                </Text>
                {a.status === 'done' && (
                  <Text mono color={ORANGE}>
                    ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱
                  </Text>
                )}
                <Text mono color={needs ? INK : undefined}>
                  {bar(a.contextPct)} {a.contextPct}%
                </Text>
                <Text dimColor={!needs} color={needs ? INK : undefined}>
                  ${a.costUsd.toFixed(2)}
                  {a.model ? ' · ' + a.model : ''}
                </Text>
                {a.status === 'done' && (
                  <Button label="Mark checked" variant="secondary" onPress={() => markChecked($, a.id)} />
                )}
              </Box>
            )
          })}
        </Box>
      </Box>
    )
  })
}
