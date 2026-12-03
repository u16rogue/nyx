/** @jsxImportSource @opentui/solid */
import { Plugin } from "@opencode/plugin/tui"
import type { Context } from "@opencode/plugin/tui/context"
import { For, Show, createEffect, createMemo, createSignal, on, onCleanup, untrack } from "solid-js"

const OPENROUTER_API = "https://openrouter.ai/api/v1"
const OPENROUTER_PACKAGE = "@opencode/ai/providers/openrouter"
const REFRESH_MS = 60_000
// OpenRouter settles a request's cost a moment after it finishes, so wait before refetching on a cost change.
const SETTLE_MS = 5_000
const MIN_AGE_MS = 10_000

type Usage = { total: number; limit?: number; window?: string }
type UsageState = { usage?: Usage; error?: string; time: number }
// Provider total and session cost at the moment the session was first seen, used to attribute later spend.
type Baseline = { provider: number; session: number }

const money = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" })

const WINDOW_SUFFIX: Record<string, string> = { daily: "/day", weekly: "/wk", monthly: "/mo" }

async function openrouterGet(api_key: string, path: string): Promise<any> {
  const response = await fetch(`${OPENROUTER_API}${path}`, { headers: { Authorization: `Bearer ${api_key}` } })
  if (!response.ok) throw new Error(`${path}: HTTP ${response.status}`)
  return ((await response.json()) as { data: unknown }).data
}

async function usageFetch(api_key: string): Promise<Usage> {
  const key = await openrouterGet(api_key, "/key")
  // The budget that blocks first: covers the key's own limit, guardrails and workspace budgets.
  const budget = key.effective_budget
  if (budget) return { total: budget.spend_usd, limit: budget.limit_usd, window: budget.reset_interval ?? undefined }
  if (key.limit != null) {
    const window: string | undefined = key.limit_reset ?? undefined
    const total =
      window === "daily"
        ? key.usage_daily
        : window === "weekly"
          ? key.usage_weekly
          : window === "monthly"
            ? key.usage_monthly
            : key.usage
    return { total, limit: key.limit, window }
  }
  // No per-key cap, so the account balance is the limit.
  const credits = await openrouterGet(api_key, "/credits").catch(() => undefined)
  if (credits) return { total: credits.total_usage, limit: credits.total_credits }
  return { total: key.usage }
}

// The OpenRouter integration to track, `active` when the session itself runs on it.
// A session on another provider still tracks the OpenRouter provider of its location.
function openrouterTarget(context: Context, session_id: string): { integration_id: string; active: boolean } | undefined {
  const session = context.data.session.get(session_id)
  const providers = context.data.location.provider.list(session?.location) ?? []
  const providerIsOpenrouter = (provider: (typeof providers)[number]) =>
    provider.package.startsWith(OPENROUTER_PACKAGE) || (provider.canonical ?? provider.id) === "openrouter"
  const provider_id = session?.model?.providerID ?? context.ui.model.current()?.providerID
  const current = provider_id ? providers.find((item) => item.id === provider_id) : undefined
  if (current ? providerIsOpenrouter(current) : provider_id === "openrouter")
    return { integration_id: current?.integrationID ?? provider_id!, active: true }
  const other = providers.find(providerIsOpenrouter)
  if (other) return { integration_id: other.integrationID ?? other.id, active: false }
}

async function apiKeyFind(context: Context, integration_id: string) {
  const credentials = await context.client.credential.list().catch(() => [])
  const entry = credentials.find((item) => item.integrationID === integration_id && item.active)
  if (entry?.value.type === "key") return entry.value.key
  return process.env.OPENROUTER_API_KEY
}

export default Plugin.define({
  id: "openrouter-tracker",
  setup(context) {
    const [states, setStates] = createSignal<Record<string, UsageState>>({})
    const [baselines, setBaselines] = createSignal<Record<string, Baseline>>({})
    const inflight = new Set<string>()
    const timers = new Map<string, ReturnType<typeof setTimeout>>()

    async function usageRefresh(integration_id: string, force = false) {
      const previous = states()[integration_id]
      if (inflight.has(integration_id)) return
      if (!force && previous && Date.now() - previous.time < MIN_AGE_MS) return
      inflight.add(integration_id)
      try {
        const api_key = await apiKeyFind(context, integration_id)
        if (!api_key) throw new Error("no api key")
        const usage = await usageFetch(api_key)
        setStates((all) => ({ ...all, [integration_id]: { usage, time: Date.now() } }))
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error)
        // Keep the last good numbers around, only flag that they are stale.
        setStates((all) => ({ ...all, [integration_id]: { ...all[integration_id], error: message, time: Date.now() } }))
      } finally {
        inflight.delete(integration_id)
      }
    }

    function usageSchedule(integration_id: string, delay: number) {
      clearTimeout(timers.get(integration_id))
      timers.set(
        integration_id,
        setTimeout(() => {
          timers.delete(integration_id)
          void usageRefresh(integration_id, true)
        }, delay),
      )
    }

    function Limits(props: { sessionID: string }) {
      const theme = () => context.theme
      const found = createMemo(() => openrouterTarget(context, props.sessionID))
      const target = createMemo(() => found()?.integration_id)
      const active = createMemo(() => found()?.active ?? false)
      const root_id = createMemo(() => context.data.session.root(props.sessionID))
      const session_cost = createMemo(() => context.data.session.cost(root_id()))

      createEffect(
        on(target, (integration_id) => {
          if (integration_id) void usageRefresh(integration_id)
        }),
      )
      createEffect(
        on(
          session_cost,
          () => {
            // Only a session on OpenRouter spends there, the others rely on the interval.
            const integration_id = target()
            if (integration_id && active()) usageSchedule(integration_id, SETTLE_MS)
          },
          { defer: true },
        ),
      )
      const interval = setInterval(() => {
        const integration_id = target()
        if (integration_id) void usageRefresh(integration_id)
      }, REFRESH_MS)
      onCleanup(() => clearInterval(interval))

      const state = createMemo(() => {
        const integration_id = target()
        return integration_id ? states()[integration_id] : undefined
      })

      const color = () => {
        const usage = state()?.usage
        if (!usage?.limit) return theme().text.muted
        const ratio = usage.total / usage.limit
        if (ratio >= 1) return theme().text.feedback.error.base
        if (ratio >= 0.9) return theme().text.feedback.warning.base
        return theme().text.muted
      }

      // Snapshot on first sight, and again if the provider total drops (budget window reset).
      createEffect(() => {
        const usage = state()?.usage
        if (!usage) return
        const id = root_id()
        const baseline = baselines()[id]
        if (baseline && usage.total >= baseline.provider) return
        const session = untrack(session_cost)
        setBaselines((all) => ({ ...all, [id]: { provider: usage.total, session } }))
      })

      // Provider spend since the baseline that the session counter did not account for.
      const hidden = () => {
        const usage = state()?.usage
        const baseline = baselines()[root_id()]
        if (!usage || !baseline) return 0
        return Math.max(0, usage.total - baseline.provider - (session_cost() - baseline.session))
      }

      const rows = () => {
        const usage = state()?.usage
        if (!usage) return []
        const limit = usage.limit != null ? money.format(usage.limit) : "∞"
        const suffix = (usage.window && WINDOW_SUFFIX[usage.window]) ?? ""
        const provider_total = {
          key: "Provider Total",
          value: `${money.format(usage.total)} / ${limit}${suffix}`,
          colored: true,
        }
        // The session rows compare the session's cost with the provider's, meaningless when it runs elsewhere.
        if (!active()) return [provider_total]
        const session = session_cost()
        return [
          { key: "Session", value: money.format(session), colored: false },
          { key: "Hidden", value: money.format(hidden()), colored: false },
          { key: "Session Total", value: money.format(session + hidden()), colored: false },
          provider_total,
        ]
      }

      const percent = () => {
        const usage = state()?.usage
        if (!usage?.limit) return
        return Math.round((usage.total / usage.limit) * 100)
      }

      // Same layout as the built-in sidebar "Context" section it sits above.
      return (
        <Show when={target() && state() && (active() || state()?.usage)}>
          <box>
            <text fg={theme().text.base}>
              <b>OpenRouter</b>
            </text>
            <For each={rows()}>
              {(row) => (
                <box flexDirection="row" justifyContent="space-between">
                  <text fg={theme().text.muted}>{row.key}</text>
                  <text fg={row.colored ? color() : theme().text.muted}>{row.value}</text>
                </box>
              )}
            </For>
            <Show when={percent() !== undefined}>
              <text fg={color()}>{`${percent()}% used`}</text>
            </Show>
            <Show when={state()?.error}>
              {(error) => (
                <text fg={theme().text.faint} wrapMode="word">
                  {state()?.usage ? `stale: ${error()}` : error()}
                </text>
              )}
            </Show>
          </box>
        </Show>
      )
    }

    const stopSidebar = context.ui.slot({
      prepend: "sidebar.content",
      render: (input) => <Limits sessionID={input.sessionID} />,
    })

    context.keymap.layer(() => ({
      mode: "global",
      commands: [
        {
          id: "openrouter-tracker.refresh",
          title: "Refresh OpenRouter spend",
          group: "OpenRouter",
          palette: true,
          slash: { name: "openrouter-refresh" },
          run: () => {
            const route = context.ui.router.current()
            const integration_id =
              route.type === "session" ? openrouterTarget(context, route.sessionID)?.integration_id : undefined
            if (integration_id) void usageRefresh(integration_id, true)
            else context.ui.toast.show({ message: "No OpenRouter provider for the current session", variant: "info" })
          },
        },
      ],
    }))

    return () => {
      stopSidebar()
      for (const timer of timers.values()) clearTimeout(timer)
      timers.clear()
    }
  },
})
