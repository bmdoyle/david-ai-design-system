/**
 * Deploys the Goodhood system in dependency order.
 *
 * Robinhood Chain is not a supported target yet: it has no public RPC or chain ID.
 * These contracts are plain EVM, so when an endpoint exists, add it to
 * hardhat.config.js and this script runs against it unchanged.
 *
 * Required env:
 *   DEPLOYER_KEY        deploying account
 *   SETTLEMENT_TOKEN    settlement asset, e.g. USDC
 *   EQUITY_TOKEN        tokenized HOOD the reserve should accumulate
 *   ROUTER              Uniswap-V2-style router for the GOOD/settlement fee swap
 *   TREASURY            recipient of the non-reserve fee share
 * Optional:
 *   INTERMEDIATE_TOKEN  extra hop when no direct settlement/equity pool exists
 *   INITIAL_SUPPLY      whole GOOD tokens, default 1,000,000,000
 */
const { ethers } = require("hardhat");

function required(name) {
  const value = process.env[name];
  if (!value) throw new Error(`Missing required env var: ${name}`);
  return value;
}

async function main() {
  const [deployer] = await ethers.getSigners();
  const settlementToken = required("SETTLEMENT_TOKEN");
  const equityToken = required("EQUITY_TOKEN");
  const router = required("ROUTER");
  const treasury = required("TREASURY");
  const intermediate = process.env.INTERMEDIATE_TOKEN || ethers.ZeroAddress;
  const supply = ethers.parseUnits(process.env.INITIAL_SUPPLY || "1000000000", 18);

  console.log(`Deploying from ${deployer.address}`);

  const reserve = await (await ethers.getContractFactory("HoodReserve"))
    .deploy(deployer.address, settlementToken, ethers.ZeroAddress);
  await reserve.waitForDeployment();
  console.log(`HoodReserve       ${reserve.target}`);

  const adapter = await (await ethers.getContractFactory("DexEquityAdapter"))
    .deploy(router, settlementToken, equityToken, intermediate);
  await adapter.waitForDeployment();
  console.log(`DexEquityAdapter  ${adapter.target}`);

  await (await reserve.setAdapter(adapter.target)).wait();

  const good = await (await ethers.getContractFactory("GoodhoodToken"))
    .deploy(deployer.address, treasury, router, settlementToken, reserve.target, supply);
  await good.waitForDeployment();
  console.log(`GoodhoodToken     ${good.target}`);

  await (await reserve.setFunder(good.target)).wait();
  console.log("Reserve funder set to the token.");

  console.log("\nRemaining manual steps:");
  console.log("  1. Create the GOOD/settlement pool and add liquidity.");
  console.log("  2. good.setAmmPair(<pair>, true)  — fees are inert until this is set.");
  console.log("  3. Verify all three contracts on the block explorer.");
  console.log("  4. Consider transferring ownership to a multisig or timelock.");
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
