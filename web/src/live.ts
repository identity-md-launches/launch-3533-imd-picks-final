/**
 * Whether the V14 atomic checkout is live: the code at its fixed CREATE2 address hashes to the committed build.
 * One shared read, refreshed every 5 minutes and on demand; "checking" until the first answer, "error" if Ethereum
 * could not be read (payment stays closed).
 */
import { useSyncExternalStore } from "react";
import { publicClient } from "./config";
import { checkoutLive, type Live } from "./engine/checkout";

export type LiveState = Live | "checking" | "error";
let state: LiveState = "checking";
let at = 0;
let inflight: Promise<LiveState> | null = null;
const subs = new Set<() => void>();

export function refreshLive(force = false): Promise<LiveState> {
  if (!force && state !== "checking" && state !== "error" && Date.now() - at < 300_000) return Promise.resolve(state);
  inflight ??= checkoutLive(publicClient as never)
    .then((s) => s as LiveState, () => "error" as const)
    .then((s) => { state = s; at = Date.now(); subs.forEach((f) => f()); return s; })
    .finally(() => { inflight = null; });
  return inflight;
}

/** Synchronous read of the last answer; App subscribes with useCheckoutLive so every label re-renders on a change. */
export const paidOpen = () => state === "verified";

export function useCheckoutLive(): LiveState {
  const s = useSyncExternalStore((f) => { subs.add(f); if (typeof window !== "undefined") void refreshLive(); return () => subs.delete(f); }, () => state, () => state);
  return s;
}
