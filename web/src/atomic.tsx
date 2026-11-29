/**
 * V14 checkout: one transaction through ImdPicksCheckout (engine/checkout.ts) pays the tier price, buys the genuine
 * Swarm job through the IdentityMD Intake and pays the burn and both developer rewards, or reverts and charges nothing.
 * No settlement Worker, verifier key or owner is involved. After payment the sheet follows the job on the Intake
 * (Completed event) and links the report; the same selection from the same wallet is never charged twice and always
 * reopens its own report instead. ActivationCard (#/admin) sends the one permissionless deployment transaction.
 */
import { useEffect, useRef, useState } from "react";
import { formatEther, type Address, type Hash } from "viem";
import { CHAIN_ID, errText, etherscan, publicClient, short } from "./config";
import * as co from "./engine/checkout";
import { getLatency, liveSlip, recheckForPayment, useSlip } from "./games";
import { deliverByFor, leadFor } from "./engine/deadline";
import { useQuestion } from "./prefs";
import { getFeedback } from "./swarm";
import { jobBody, outcomeOf, type Outcome } from "./orders";
import { fmt, useDialog, useWallet } from "./wallet";
import { getLang, useT } from "./i18n";
import { imd, priceFor } from "./engine/pricing";
import { TierTable, priceText } from "./tiers";
import { refreshLive, useCheckoutLive } from "./live";

const reportHref = (requestId: Hash, block: bigint) => `#/r/${requestId}/${block}`;
const STATUS_TEXT = ["Report delivered", "Refused by the Swarm", "Ended without a result"];

/** The paid job's progress: polls the Intake's Completed event every 20 s until the Swarm answers. */
function JobProgress({ requestId, block, onOpen }: { requestId: Hash; block: bigint | null; onOpen: () => void }) {
  const t = useT();
  const [out, setOut] = useState<Outcome | undefined>(undefined);
  useEffect(() => {
    let stop = false;
    const tick = () => outcomeOf(requestId, block ?? undefined).then((o) => { if (!stop) setOut(o); }, () => {});
    tick();
    const id = setInterval(() => { if (!stop) tick(); }, 20_000);
    return () => { stop = true; clearInterval(id); };
  }, [requestId, block]);
  const done = out && out.status === 0;
  return (
    <div className="stack" role="status">
      <p className="note">{t("Swarm job {id} submitted. The report appears here and under My Research when the Swarm delivers it.", { id: short(requestId) })}</p>
      <p className={out && out.status !== 0 ? "note err" : "fine"}>{out === undefined || out === null ? t("The Swarm is researching…") : t(STATUS_TEXT[out.status] ?? "Ended without a result")}</p>
      <p className="wrap-row">
        {done && block !== null && <a className="btn primary" href={reportHref(requestId, block)} onClick={onOpen}>{t("Open the report")}</a>}
        <a className="btn ghost small" href="#/mine" onClick={onOpen}>{t("My Research")}</a>
      </p>
    </div>
  );
}

export function AtomicCheckout({ onClose }: { onClose: () => void }) {
  const t = useT();
  const rawSlip = useSlip();
  const slip = liveSlip(rawSlip);
  const live = useCheckoutLive();
  const { address, chainId, balance, client, openSheet, switchChain, refresh } = useWallet();
  const question = useQuestion();
  const job = jobBody(slip, question, getFeedback(), getLang());
  const n = slip.length;
  const [q, setQ] = useState<co.Quote | null>(null);
  const [paid, setPaid] = useState<{ requestId: Hash; block: bigint | null } | null>(null);
  const [busy, setBusy] = useState<"approve" | "pay" | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [revised, setRevised] = useState(false);
  const [adult, setAdult] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  useDialog(box);
  const open = live === "verified";

  const load = async () => {
    if (!address || !open || n === 0) return;
    const got = await co.quote(publicClient as never, address as Address, n, job.slipId);
    setQ(got);
    if (got.existing && paid?.requestId !== got.existing) {
      const orders = await co.ordersOf(publicClient as never, address as Address).catch(() => []);
      const o = orders.find((x) => x.requestId === got.existing);
      const block = o ? await co.purchaseBlock(publicClient as never, o.requestId, o.paidAt).catch(() => null) : null;
      setPaid({ requestId: got.existing, block });
    }
  };
  useEffect(() => { setQ(null); load().catch((e) => setMsg(errText(e))); }, [address, open, job.slipId, n]); // eslint-disable-line
  useEffect(() => { const k = (e: KeyboardEvent) => e.key === "Escape" && !busy && onClose(); addEventListener("keydown", k); return () => removeEventListener("keydown", k); }, [busy, onClose]);

  const act = async (kind: NonNullable<typeof busy>, fn: () => Promise<unknown>) => {
    setBusy(kind); setMsg(null);
    try { await fn(); } catch (e) { setMsg(errText(e)); } finally { setBusy(null); refresh(); await load().catch(() => {}); }
  };
  const s = co.shares(Math.min(Math.max(n, 1), 14));
  const canPay = open && !!q && q.intakeOk && q.enough && !q.existing && adult && n > 0 && n <= co.MAX_EVENTS && !paid;
  const due = deliverByFor(slip);

  const pay = () => client && act("pay", async () => {
    // Rechecked at the charge boundary: the contract still verifies, the schedule still holds, the tier is unchanged.
    if ((await refreshLive(true)) !== "verified") throw new Error(t("The checkout contract is not on Ethereum yet, so nothing can be charged. Your selection stays saved in this browser."));
    const chk = await recheckForPayment(rawSlip);
    if (chk.status === "unavailable") throw new Error(t("Could not confirm the schedule for {x}. Nothing was charged. Review your selection and try again.", { x: chk.unavailable.join(", ") || "ESPN" }));
    if (chk.changed || !chk.eligible.length || priceFor(chk.eligible.length) !== q?.price) { setRevised(true); return; }
    if (!deliverByFor(chk.eligible)) throw new Error(t("This event is past its research deadline for a selection of this size."));
    const body = jobBody(chk.eligible, question, getFeedback(), getLang());
    const b = await co.buy(publicClient as never, client, { selectionId: body.slipId, events: chk.eligible.length, body: body.body });
    setPaid({ requestId: b.requestId, block: b.block });
  });

  return (
    <div className="sheet-bg" onClick={() => !busy && onClose()}>
      <div ref={box} tabIndex={-1} className="sheet wide" role="dialog" aria-modal="true" aria-labelledby="ac-h" onClick={(e) => e.stopPropagation()}>
        <div className="sheet-head"><h2 id="ac-h">{t(n === 1 ? "Pay {p} IMD for 1 event" : "Pay {p} IMD for {n} events", { n, p: priceText(n) })}</h2><button className="x" aria-label={t("Close")} onClick={onClose} disabled={!!busy}>×</button></div>
        {live === "checking" && <p className="note" role="status">{t("Checking the checkout contract…")}</p>}
        {(live === "absent" || live === "error") && <p className="note err" role="alert">{t("The checkout contract is not on Ethereum yet, so nothing can be charged. Your selection stays saved in this browser.")}</p>}
        {live === "mismatch" && <p className="note err" role="alert">{t("The contract at the checkout address is not the published IMD PICKS checkout, so payment is closed.")}</p>}
        {q && !q.intakeOk && <p className="note err" role="alert">{t("The Intake no longer sells this job for 0.5 IMD, so payment is closed. Nothing was charged.")}</p>}
        <section aria-labelledby="ac-sel"><h3 id="ac-sel">{t("Selected events")}</h3>
          <ul className="sel-list">{slip.map((g) => <li key={g.key}>{g.label}</li>)}</ul></section>
        <dl className="facts">
          <div><dt>{t(n === 1 ? "Complete analysis of 1 event" : "Complete analysis of {n} events", { n })}</dt><dd className="num">{priceText(n)} IMD</dd></div>
          {address && <div><dt>{t("Your IMD balance")}</dt><dd className="num">{fmt(q?.balance ?? balance, 18, 3)} IMD</dd></div>}
        </dl>
        <TierTable n={n} compact />
        {paid ? <JobProgress requestId={paid.requestId} block={paid.block} onOpen={onClose} />
          : !address ? <button className="btn primary block" onClick={() => openSheet(true)}>{t("Connect a wallet to pay")}</button>
          : chainId !== CHAIN_ID ? <button className="btn primary block" onClick={switchChain}>{t("Switch to Ethereum")}</button>
          : <>
            {open && !q && <p className="note" role="status">{t("Checking your order on Ethereum…")}</p>}
            {q && !q.enough && <p className="note err">{t("You need {x} IMD.", { x: formatEther(q.price - q.balance) })} <a className="btn small primary" href="#/swap" onClick={onClose}>{t("Buy IMD")}</a></p>}
            <label className="check"><input type="checkbox" checked={adult} onChange={(e) => setAdult(e.target.checked)} /> {t("I am of legal age where I live and understand the report is analysis, not a guarantee.")}</label>
            {q?.needsApproval
              ? <button className="btn primary block" disabled={!canPay || !!busy} onClick={() => client && act("approve", () => co.approveExact(publicClient as never, client, q.price))}>{t(busy === "approve" ? "Waiting for your wallet…" : "Allow exactly {p} IMD for this payment", { p: imd(q.price) })}</button>
              : <button className="btn primary block" disabled={!canPay || !!busy} onClick={pay}>{t(busy === "pay" ? "Waiting for your wallet…" : "Pay {p} IMD and start the Swarm", { p: priceText(n) })}</button>}
          </>}
        {revised && <p className="note err" role="alert">{t("Your selection changed while checkout was open (start times, prices or research deadlines). Review the revised selection above, then confirm again.")}</p>}
        {msg && <p className="note err" role="alert">{t(msg)}</p>}
        <p className="fine">{t("One transaction pays {p} IMD: 0.5 IMD buys the Swarm job, {b} IMD is burned and {d} IMD goes to each developer wallet. If any part fails, the whole transaction reverts and nothing is charged.", { p: imd(s.price), b: imd(s.burn), d: imd(s.wallet1) })}</p>
        <p className="fine">{t("Payment is final. There is no refund if the Swarm refuses the job or does not deliver. The same selection cannot be charged twice from this wallet.")}</p>
        <p className="fine">{n > 0 && due && t("Estimated delivery about {m} min after payment", { m: leadFor(n, getLatency()).estimatedDeliveryMin })} <a href={etherscan("address", co.CHECKOUT)} target="_blank" rel="noreferrer">{short(co.CHECKOUT)}</a></p>
      </div>
    </div>
  );
}

/** The request ids of a wallet's checkout orders (contract storage), for My Research. Empty until the contract is live. */
export function useCheckoutOrderIds(address?: Address | null) {
  const live = useCheckoutLive();
  const [ids, setIds] = useState<Hash[]>([]);
  const [tick, setTick] = useState(0);
  useEffect(() => {
    if (!address || live !== "verified") { setIds([]); return; }
    co.ordersOf(publicClient as never, address).then((o) => setIds(o.map((x) => x.requestId)), () => {});
  }, [address, live, tick]);
  return { ids, reload: () => setTick((x) => x + 1) };
}

/** #/admin: the one-time, permissionless deployment of the checkout contract at its fixed address. English only, like the other operator cards. */
export function ActivationCard() {
  const live = useCheckoutLive();
  const { address, chainId, client, openSheet, switchChain } = useWallet();
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [tx, setTx] = useState<Hash | null>(null);
  const deploy = async () => {
    if (!client?.account) return;
    setBusy(true); setMsg(null);
    try {
      const d = co.deploymentTx();
      const h = await client.sendTransaction({ account: client.account, chain: client.chain, to: d.to, data: d.data, value: 0n });
      setTx(h);
      const r = await publicClient.waitForTransactionReceipt({ hash: h });
      setMsg(r.status === "success" ? "Deployed." : "The deployment transaction reverted.");
      await refreshLive(true);
    } catch (e) { setMsg(errText(e)); } finally { setBusy(false); }
  };
  return (
    <section className="card stack" aria-labelledby="act-h">
      <h2 id="act-h">Checkout contract (V14)</h2>
      <dl className="facts">
        <div><dt>Address</dt><dd><a href={etherscan("address", co.CHECKOUT)} target="_blank" rel="noreferrer">{short(co.CHECKOUT)}</a></dd></div>
        <div><dt>Status</dt><dd>{live === "verified" ? "live: code matches the committed build" : live === "absent" ? "not deployed yet" : live === "mismatch" ? "code does not match: payment stays closed" : live === "error" ? "Ethereum could not be read" : "checking…"}</dd></div>
        <div><dt>Expected runtime hash</dt><dd className="num">{short(co.RUNTIME_HASH)}</dd></div>
      </dl>
      {live === "absent" && <>
        <p className="fine">The contract has no owner. One transaction from any wallet deploys it at this exact address through the deterministic deployment proxy {short(co.CREATE2_PROXY)}. It costs gas only (about 1.4 million gas), no IMD. Checkout opens on this site as soon as it confirms.</p>
        {!address ? <button className="btn primary" onClick={() => openSheet(true)}>Connect wallet</button>
          : chainId !== CHAIN_ID ? <button className="btn primary" onClick={switchChain}>Switch to Ethereum</button>
          : <button className="btn primary" disabled={busy} onClick={deploy}>{busy ? "Waiting for your wallet…" : "Deploy the checkout contract"}</button>}
      </>}
      {tx && <p className="fine"><a href={etherscan("tx", tx)} target="_blank" rel="noreferrer">{short(tx)}</a></p>}
      {msg && <p className="note" role="status">{msg}</p>}
    </section>
  );
}
