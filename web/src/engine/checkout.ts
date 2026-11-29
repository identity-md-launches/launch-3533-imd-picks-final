/**
 * V14 atomic checkout SDK (contracts/src/ImdPicksCheckout.sol). One customer transaction pays the tier price, buys the
 * genuine Swarm job through the IdentityMD Intake (job.open@job-1, 0.5 IMD) and pays the burn and both developer
 * rewards, or reverts and charges nothing. No verifier, keeper, Worker or owner is involved at any point.
 *
 * The contract is deployed (by anyone, once) through Arachnid's deterministic CREATE2 proxy, so its address is known
 * before deployment and compiled in here. The site opens payment only when the code at that address hashes to the
 * runtime hash of the committed source build: nothing else can ever be paid.
 */
import { decodeEventLog, getContractAddress, keccak256, stringToHex, type Address, type Hash, type Hex, type PublicClient, type WalletClient } from "viem";
import { CHECKOUT_ARTIFACT, checkoutAbi } from "./checkout-artifact";
import { priceFor, splitOf } from "./pricing";

export { checkoutAbi };
export const CHECKOUT: Address = CHECKOUT_ARTIFACT.address as Address;
export const CREATE2_PROXY: Address = CHECKOUT_ARTIFACT.proxy as Address;
export const CHECKOUT_SALT: Hex = CHECKOUT_ARTIFACT.salt as Hex;
export const RUNTIME_HASH: Hash = CHECKOUT_ARTIFACT.runtimeHash as Hash;
export const SWARM_PRICE = 5n * 10n ** 17n;
export const MAX_EVENTS = 14;
export const MAX_BODY_BYTES = 16_384;

/** The CREATE2 address recomputed from the committed init code (tests assert it equals CHECKOUT). */
export const predictedAddress = (): Address =>
  getContractAddress({ opcode: "CREATE2", from: CREATE2_PROXY, salt: CHECKOUT_SALT, bytecode: CHECKOUT_ARTIFACT.initCode as Hex });
/** The one deployment transaction: to the proxy, data = salt ++ init code, no value. Anyone can send it. */
export const deploymentTx = () => ({ to: CREATE2_PROXY, data: (CHECKOUT_SALT + CHECKOUT_ARTIFACT.initCode.slice(2)) as Hex, value: 0n });

export type Live = "absent" | "verified" | "mismatch";
/** Classifies on-chain code: no code yet, exactly the committed build, or anything else (never paid). */
export const classifyCode = (code: Hex | undefined): Live => (!code || code === "0x" ? "absent" : keccak256(code) === RUNTIME_HASH ? "verified" : "mismatch");
export async function checkoutLive(pc: PublicClient): Promise<Live> {
  return classifyCode(await pc.getCode({ address: CHECKOUT }));
}

/** The selection's order id: the same selected events always give the same id, so the contract refuses a second charge. */
export const clientOrderIdOf = (selectionId: string): Hash => keccak256(stringToHex(`imd-picks:checkout:v14:${selectionId.toLowerCase()}`));

export type Quote = { price: bigint; intakePrice: bigint; balance: bigint; allowance: bigint; intakeOk: boolean; enough: boolean; needsApproval: boolean; existing: Hash | null };
export async function quote(pc: PublicClient, customer: Address, events: number, selectionId: string): Promise<Quote> {
  const n = Math.min(Math.max(events, 1), MAX_EVENTS);
  const [[price, intakePrice, balance, allowance], existing] = await Promise.all([
    pc.readContract({ address: CHECKOUT, abi: checkoutAbi, functionName: "quote", args: [customer, n] }) as Promise<readonly [bigint, bigint, bigint, bigint]>,
    pc.readContract({ address: CHECKOUT, abi: checkoutAbi, functionName: "requestOf", args: [customer, clientOrderIdOf(selectionId)] }) as Promise<Hash>,
  ]);
  if (price !== priceFor(n)) throw new Error("The checkout contract's price does not match this site; nothing can be charged.");
  return { price, intakePrice, balance, allowance, intakeOk: intakePrice > 0n && intakePrice <= SWARM_PRICE, enough: balance >= price, needsApproval: allowance < price, existing: /^0x0{64}$/.test(existing) ? null : existing };
}

const ERC20 = [{ type: "function", name: "approve", stateMutability: "nonpayable", inputs: [{ name: "s", type: "address" }, { name: "v", type: "uint256" }], outputs: [{ name: "", type: "bool" }] }] as const;
const IMD: Address = "0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7";
const acct = (w: WalletClient) => { if (!w.account) throw new Error("Connect a wallet to pay"); return { account: w.account, chain: w.chain }; };

/** Approves exactly the price for the checkout contract (never an unlimited allowance). */
export async function approveExact(pc: PublicClient, w: WalletClient, price: bigint): Promise<Hash> {
  const hash = await w.writeContract({ ...acct(w), address: IMD, abi: ERC20, functionName: "approve", args: [CHECKOUT, price] });
  const r = await pc.waitForTransactionReceipt({ hash });
  if (r.status !== "success") throw new Error("The approval failed on Ethereum. Nothing was charged.");
  return hash;
}

export type Bought = { requestId: Hash; tx: Hash; block: bigint; price: bigint };
/** Simulates first (a revert shows before anything is signed), then sends one `buy` and reads the request id from its receipt. */
export async function buy(pc: PublicClient, w: WalletClient, a: { selectionId: string; events: number; body: string }): Promise<Bought> {
  const body = stringToHex(a.body);
  if (a.events < 1 || a.events > MAX_EVENTS) throw new Error("Select 1 to 14 events.");
  if ((body.length - 2) / 2 > MAX_BODY_BYTES) throw new Error("This selection is too long for one Swarm job. Remove an event and try again.");
  const price = priceFor(a.events);
  const args = [clientOrderIdOf(a.selectionId), a.events, price, body] as const;
  const { request } = await pc.simulateContract({ ...acct(w), address: CHECKOUT, abi: checkoutAbi, functionName: "buy", args });
  const tx = await w.writeContract(request);
  const r = await pc.waitForTransactionReceipt({ hash: tx });
  if (r.status !== "success") throw new Error("The payment transaction reverted, so nothing was charged.");
  const got = purchasedIn(r.logs);
  if (!got) throw new Error("The payment confirmed but its Swarm job id could not be read. Open My Research to recover it.");
  return { requestId: got.requestId, tx, block: r.blockNumber, price };
}

type RawLog = { address: Address; topics: readonly Hex[] | Hex[]; data: Hex };
/** The Purchased event of a receipt, from the checkout contract only. */
export function purchasedIn(logs: readonly RawLog[]) {
  for (const l of logs) {
    if (l.address.toLowerCase() !== CHECKOUT.toLowerCase()) continue;
    try {
      const d = decodeEventLog({ abi: checkoutAbi, data: l.data, topics: l.topics as [Hex, ...Hex[]] });
      if (d.eventName === "Purchased") return d.args as unknown as { requestId: Hash; customer: Address; clientOrderId: Hash; events: number; price: bigint; swarm: bigint; burn: bigint; wallet1: bigint; wallet2: bigint; bodyHash: Hash };
    } catch { /* another event */ }
  }
  return null;
}

export type CheckoutOrder = { requestId: Hash; customer: Address; events: number; paidAt: number; price: bigint; clientOrderId: Hash; bodyHash: Hash };
/** Every order of a wallet, read from contract storage (no log ranges), newest first: recovery on any device. */
export async function ordersOf(pc: PublicClient, customer: Address): Promise<CheckoutOrder[]> {
  const n = Number(await pc.readContract({ address: CHECKOUT, abi: checkoutAbi, functionName: "orderCount", args: [customer] }));
  const ids: Hash[] = [];
  for (let i = 0; i < n; i += 50) ids.push(...((await pc.readContract({ address: CHECKOUT, abi: checkoutAbi, functionName: "orderIdsOf", args: [customer, BigInt(i), 50n] })) as Hash[]));
  const rows = await Promise.all(ids.map(async (requestId) => {
    const [c, events, paidAt, price, clientOrderId, bodyHash] = (await pc.readContract({ address: CHECKOUT, abi: checkoutAbi, functionName: "orders", args: [requestId] })) as readonly [Address, number, number, bigint, Hash, Hash];
    return { requestId, customer: c, events: Number(events), paidAt: Number(paidAt), price, clientOrderId, bodyHash };
  }));
  return rows.reverse();
}

/** The block of an order's payment (= the Intake's Requested log), found from its timestamp with one narrow log read. */
export async function purchaseBlock(pc: PublicClient, requestId: Hash, paidAt: number): Promise<bigint | null> {
  const head = await pc.getBlock();
  const back = BigInt(Math.max(0, Math.floor((Number(head.timestamp) - paidAt) / 12)));
  const lo = head.number - back - 64n, hi = head.number - (back * 9n) / 10n + 64n;
  const ev = checkoutAbi.find((x) => x.type === "event" && x.name === "Purchased")!;
  for (let f = lo; f <= (hi > head.number ? head.number : hi); f += 5_000n) {
    const to = f + 4_999n > head.number ? head.number : f + 4_999n;
    const logs = (await pc.getLogs({ address: CHECKOUT, event: ev as never, args: { requestId } as never, fromBlock: f, toBlock: to })) as unknown as { blockNumber: bigint }[];
    if (logs[0]) return logs[0].blockNumber;
  }
  return null;
}

/** The split the contract pays for an event count (mirror of ImdPicksCheckout.splitOf). */
export const shares = (events: number) => { const p = priceFor(events); const s = splitOf(p); return { price: p, swarm: s.swarm, burn: s.burn, wallet1: s.wallet1, wallet2: s.wallet2 }; };
