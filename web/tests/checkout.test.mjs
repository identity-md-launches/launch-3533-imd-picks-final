// V14 atomic checkout: the site's SDK (src/engine/checkout.ts) against the committed contract build.
// Offline tests always run. With ANVIL_URL set to a local anvil fork of Ethereum Mainnet (anvil --fork-url <rpc>),
// the end-to-end test deploys the contract through the real CREATE2 proxy, pays with the SDK exactly as the site does,
// completes the job as the real Intake writer (impersonated, fork only) and recovers the order: SIMULATED, never live.
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { build } from "esbuild";
import { createPublicClient, createWalletClient, encodeAbiParameters, encodeEventTopics, http, keccak256, parseAbi, stringToHex } from "viem";
import { mainnet } from "viem/chains";

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "imd-checkout-"));
const bundle = async (entry) => {
  const out = path.join(tmp, path.basename(entry).replace(/\.tsx?$/, ".mjs"));
  await build({ entryPoints: [entry], bundle: true, format: "esm", platform: "node", outfile: out, logLevel: "silent", define: { "import.meta.env": "{}" } });
  return import(pathToFileURL(out).href);
};
const co = await bundle("src/engine/checkout.ts");
const E = 10n ** 18n;
const dep = JSON.parse(fs.readFileSync("../contracts/checkout.deployment.json", "utf8"));

test("compiled address is the CREATE2 address of the committed init code", () => {
  assert.equal(co.predictedAddress(), co.CHECKOUT);
  assert.equal(co.CHECKOUT, dep.address);
  assert.equal(co.RUNTIME_HASH, dep.runtimeHash);
  assert.equal(co.CHECKOUT_SALT, stringToHex("imd-picks.checkout.v14", { size: 32 }));
  const d = co.deploymentTx();
  assert.equal(d.to, "0x4e59b44847b379578588920cA78FbF26c0B4956C");
  assert.ok(d.data.startsWith(co.CHECKOUT_SALT));
  assert.equal(keccak256(`0x${d.data.slice(66)}`), dep.initCodeHash);
  assert.equal(d.value, 0n);
});

test("contract source copies are identical", () => {
  assert.equal(fs.readFileSync("../contracts/src/ImdPicksCheckout.sol", "utf8"), fs.readFileSync("../src/ImdPicksCheckout.sol", "utf8"));
});

test("only the exact committed runtime opens payment", () => {
  assert.equal(co.classifyCode(undefined), "absent");
  assert.equal(co.classifyCode("0x"), "absent");
  assert.equal(co.classifyCode("0x6080"), "mismatch");
});

test("mandatory pricing and split for every event count", () => {
  for (let n = 1; n <= 14; n++) {
    const s = co.shares(n);
    const want = n <= 4 ? E : n <= 9 ? 15n * E / 10n : 2n * E;
    const burn = n <= 4 ? E / 4n : n <= 9 ? E / 2n : 3n * E / 4n;
    const dev = n <= 4 ? E / 8n : n <= 9 ? E / 4n : 3n * E / 8n;
    assert.equal(s.price, want, `price ${n}`);
    assert.equal(s.swarm, E / 2n);
    assert.equal(s.burn, burn, `burn ${n}`);
    assert.equal(s.wallet1, dev); assert.equal(s.wallet2, dev);
    assert.equal(s.swarm + s.burn + s.wallet1 + s.wallet2, s.price);
  }
});

test("order ids are stable per selection and distinct across selections", () => {
  assert.equal(co.clientOrderIdOf("0xAB"), co.clientOrderIdOf("0xab"));
  assert.notEqual(co.clientOrderIdOf("0xab"), co.clientOrderIdOf("0xac"));
});

test("Purchased is read only from the checkout contract", () => {
  const ev = co.checkoutAbi.find((x) => x.name === "Purchased");
  const rid = keccak256("0x01"), cid = keccak256("0x02");
  const topics = encodeEventTopics({ abi: [ev], eventName: "Purchased", args: { requestId: rid, customer: "0x00000000000000000000000000000000000A11cE", clientOrderId: cid } });
  const data = encodeAbiParameters([{ type: "uint8" }, { type: "uint256" }, { type: "uint256" }, { type: "uint256" }, { type: "uint256" }, { type: "uint256" }, { type: "bytes32" }], [3, E, E / 2n, E / 4n, E / 8n, E / 8n, keccak256("0x03")]);
  assert.equal(co.purchasedIn([{ address: co.CHECKOUT, topics, data }]).requestId, rid);
  assert.equal(co.purchasedIn([{ address: "0x0000000000000000000000000000000000000001", topics, data }]), null);
});

const ANVIL = process.env.ANVIL_URL;
test("SIMULATED end to end on a Mainnet fork: deploy, pay, real Intake job, delivery, recovery, no double charge", { skip: !ANVIL && "set ANVIL_URL to an anvil Mainnet fork" }, async () => {
  const pc = createPublicClient({ chain: mainnet, transport: http(ANVIL) });
  const rpc = (method, params) => pc.request({ method, params });
  const intakeAbi = parseAbi(["function payTo() view returns (address)", "function writer() view returns (address)", "function priceOf(bytes32,address) view returns (uint256)", "function requests(bytes32) view returns (address,address,bytes4,bool)", "function complete(bytes32,uint8,bytes32,string,bytes)", "event Completed(bytes32 indexed requestId, uint8 status, bytes32 resultHash, string uri, bool delivered)"]);
  const erc20 = parseAbi(["function balanceOf(address) view returns (uint256)", "function transfer(address,uint256) returns (bool)"]);
  const IMD = "0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7", INTAKE = "0xa43e6F75ee006411F79Ac1C84120606C2330DE82";
  const wallet = (account) => createWalletClient({ chain: mainnet, transport: http(ANVIL), account });
  assert.equal(await co.checkoutLive(pc), "absent", "not deployed on Mainnet at fork time");
  const deployer = "0x00000000000000000000000000000000000de910", customer = "0x000000000000000000000000000000000000c057";
  for (const a of [deployer, customer]) { await rpc("anvil_setBalance", [a, "0x56BC75E2D63100000"]); await rpc("anvil_impersonateAccount", [a]); }
  const d = co.deploymentTx();
  const h = await wallet(deployer).sendTransaction({ to: d.to, data: d.data, value: 0n });
  assert.equal((await pc.waitForTransactionReceipt({ hash: h })).status, "success");
  assert.equal(await co.checkoutLive(pc), "verified", "deployed code matches the committed build");
  const treasury = await pc.readContract({ address: INTAKE, abi: intakeAbi, functionName: "payTo" });
  await rpc("anvil_impersonateAccount", [treasury]); await rpc("anvil_setBalance", [treasury, "0x56BC75E2D63100000"]);
  await pc.waitForTransactionReceipt({ hash: await wallet(treasury).writeContract({ address: IMD, abi: erc20, functionName: "transfer", args: [customer, 10n * E] }) });
  const bal = (a) => pc.readContract({ address: IMD, abi: erc20, functionName: "balanceOf", args: [a] });
  const sinks = [treasury, "0x000000000000000000000000000000000000dEaD", "0x83027AD9d0D5374335086c539dADD1db983441B0", "0xA02c46e76283677Ca4cB7cf152474477C0f40A88"];
  const pre = await Promise.all(sinks.map(bal));
  const q = await co.quote(pc, customer, 14, "0xselection14");
  assert.ok(q.intakeOk && q.enough && q.needsApproval && q.existing === null);
  await co.approveExact(pc, wallet(customer), q.price);
  const body = "IMD PICKS slip (SIMULATED fork test, never broadcast): 14 events";
  const b = await co.buy(pc, wallet(customer), { selectionId: "0xselection14", events: 14, body });
  const post = await Promise.all(sinks.map(bal));
  assert.deepEqual(post.map((v, i) => v - pre[i]), [E / 2n, 3n * E / 4n, 3n * E / 8n, 3n * E / 8n], "Swarm, burn, developer 1, developer 2");
  assert.equal(await bal(customer), 8n * E);
  const [payer, , , done] = await pc.readContract({ address: INTAKE, abi: intakeAbi, functionName: "requests", args: [b.requestId] });
  assert.equal(payer, co.CHECKOUT); assert.equal(done, false);
  const again = await co.quote(pc, customer, 14, "0xselection14");
  assert.equal(again.existing, b.requestId, "the same selection reopens its job");
  await assert.rejects(co.buy(pc, wallet(customer), { selectionId: "0xselection14", events: 14, body }), /AlreadyPurchased/);
  assert.equal(await bal(customer), 8n * E, "no second charge");
  const writer = await pc.readContract({ address: INTAKE, abi: intakeAbi, functionName: "writer" });
  await rpc("anvil_impersonateAccount", [writer]); await rpc("anvil_setBalance", [writer, "0x56BC75E2D63100000"]);
  await pc.waitForTransactionReceipt({ hash: await wallet(writer).writeContract({ address: INTAKE, abi: intakeAbi, functionName: "complete", args: [b.requestId, 0, keccak256("0xbeef"), "ipfs://simulated", "0x"] }) });
  const [c] = await pc.getLogs({ address: INTAKE, event: intakeAbi[5], args: { requestId: b.requestId }, fromBlock: b.block });
  assert.equal(c.args.status, 0); assert.equal(c.args.uri, "ipfs://simulated");
  const mine = await co.ordersOf(pc, customer);
  assert.equal(mine.length, 1); assert.equal(mine[0].requestId, b.requestId); assert.equal(mine[0].events, 14);
  assert.equal(await co.purchaseBlock(pc, b.requestId, mine[0].paidAt), b.block, "report route block recovered from storage + one log read");
});
