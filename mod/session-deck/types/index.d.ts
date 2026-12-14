export type Status = 'working' | 'needs' | 'done' | 'idle'

/** One Claude session as the deck shows it. Every session writes its own. */
export type Agent = {
  id: string
  label: string
  folder: string
  status: Status
  activity: string
  model: string
  contextPct: number
  costUsd: number
  startedAt: number
  updatedAt: number
  /** The chat's own color for its name bar, so split-view columns read apart. */
  hue?: number
  color?: string
  /** 2 from the name-bar version on; a card with a hue and no v is from the dropped theme tint. */
  v?: number
  /** When the status last changed (ms), for "needs you · 2m" and "done · 22m ago". */
  since?: number
  /** What the chat is waiting on the person for, so Claude Deck can show and answer it. */
  ask?: Ask | null
}

/** A permission prompt or a question, as Claude Deck shows it. */
export type Ask = {
  /** Random per prompt; the deck answers by writing answers/<id>.json. */
  id: string
  kind: 'permission' | 'question'
  tool: string
  /** The command, file or call the permission is for; for a question, its text. */
  detail: string
  description?: string
  cwd: string
  /** The app offers "yes, and don't ask again" (it has permission suggestions). */
  canAlways: boolean
  /** What "don't ask again" would allow, e.g. "Bash(npm test:*)", from the app's suggestions. */
  always?: string
  questions?: AskQuestion[]
  askedAt: number
  /** false once the deck stopped waiting: answer it in the chat. */
  open: boolean
  /** Shown, never answered from the deck: the org's security plugin keeps permission answers in the app. */
  chatOnly?: boolean
}

export type AskQuestion = {
  question: string
  header?: string
  multiSelect: boolean
  options: { label: string; description?: string }[]
}

declare module 'claude-code' {
  interface PluginState {
    'session-deck': { agents: Shaped<Agent[]>; card: Shaped<Agent | null> }
  }
}
