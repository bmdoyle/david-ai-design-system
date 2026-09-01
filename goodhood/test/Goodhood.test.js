const { expect } = require("chai");
const { ethers } = require("hardhat");
const { loadFixture } = require("@nomicfoundation/hardhat-toolbox/network-helpers");

const BPS = 10_000n;
const SUPPLY = 1_000_000_000n * 10n ** 18n; // 1B GOOD

// MockRouter rates are scaled 1e18: amountOut = amountIn * rate / 1e18.
const RATE_GOOD_USDC = 10n ** 4n; // 1 GOOD = $0.01, USDC has 6 decimals
const RATE_USDC_HOOD = 10n ** 28n; // 1 HOODx = $100, HOODx has 18 decimals

describe("Goodhood", function () {
  async function deploy() {
    const [owner, treasury, pair, alice, bob] = await ethers.getSigners();

    const MockERC20 = await ethers.getContractFactory("MockERC20");
    const usdc = await MockERC20.deploy("USD Coin", "USDC", 6);
    const hoodx = await MockERC20.deploy("Tokenized HOOD", "HOODx", 18);

    const MockRouter = await ethers.getContractFactory("MockRouter");
    const router = await MockRouter.deploy();

    const HoodReserve = await ethers.getContractFactory("HoodReserve");
    const reserve = await HoodReserve.deploy(owner.address, usdc.target, ethers.ZeroAddress);

    const DexEquityAdapter = await ethers.getContractFactory("DexEquityAdapter");
    const adapter = await DexEquityAdapter.deploy(
      router.target, usdc.target, hoodx.target, ethers.ZeroAddress
    );
    await reserve.setAdapter(adapter.target);

    const GoodhoodToken = await ethers.getContractFactory("GoodhoodToken");
    const good = await GoodhoodToken.deploy(
      owner.address, treasury.address, router.target, usdc.target, reserve.target, SUPPLY
    );

    await reserve.setFunder(good.target);
    await good.setAmmPair(pair.address, true);

    await router.setRate(good.target, usdc.target, RATE_GOOD_USDC);
    await router.setRate(usdc.target, hoodx.target, RATE_USDC_HOOD);

    // Seed the pair with inventory so it can sell GOOD to buyers.
    await good.transfer(pair.address, 100_000_000n * 10n ** 18n);

    return { owner, treasury, pair, alice, bob, usdc, hoodx, router, reserve, adapter, good };
  }

  // Simulates a buy: the AMM pair sends GOOD to the buyer.
  async function buy(good, pair, buyer, amount) {
    return good.connect(pair).transfer(buyer.address, amount);
  }

  // Simulates a sell: the trader sends GOOD back to the AMM pair.
  async function sell(good, seller, pair, amount) {
    return good.connect(seller).transfer(pair.address, amount);
  }

  describe("deployment", function () {
    it("mints a fixed supply to the deployer", async function () {
      const { good, owner, pair } = await loadFixture(deploy);
      expect(await good.name()).to.equal("Goodhood");
      expect(await good.symbol()).to.equal("GOOD");
      expect(await good.totalSupply()).to.equal(SUPPLY);
      expect(await good.balanceOf(owner.address) + await good.balanceOf(pair.address))
        .to.equal(SUPPLY);
    });

    it("exposes no mint function after construction", async function () {
      const { good } = await loadFixture(deploy);
      expect(good.interface.fragments.some((f) => f.name === "mint")).to.equal(false);
    });

    it("defaults to a 50/50 reserve split and a 5% buy fee", async function () {
      const { good } = await loadFixture(deploy);
      expect(await good.buyTaxBps()).to.equal(500n);
      expect(await good.reserveBps()).to.equal(5_000n);
      expect(await good.MAX_TAX_BPS()).to.equal(500n);
    });
  });

  describe("fee collection", function () {
    it("takes the buy fee and holds it on the token", async function () {
      const { good, pair, alice } = await loadFixture(deploy);
      const amount = 1_000_000n * 10n ** 18n;
      const expectedFee = (amount * 500n) / BPS;

      await buy(good, pair, alice, amount);

      expect(await good.balanceOf(alice.address)).to.equal(amount - expectedFee);
      expect(await good.balanceOf(good.target)).to.equal(expectedFee);
    });

    it("does not tax wallet-to-wallet transfers", async function () {
      const { good, pair, alice, bob } = await loadFixture(deploy);
      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);
      const aliceBalance = await good.balanceOf(alice.address);

      await good.connect(alice).transfer(bob.address, 1_000n * 10n ** 18n);

      expect(await good.balanceOf(bob.address)).to.equal(1_000n * 10n ** 18n);
      expect(await good.balanceOf(alice.address)).to.equal(aliceBalance - 1_000n * 10n ** 18n);
    });

    it("exempts the owner and treasury", async function () {
      const { good, owner, treasury } = await loadFixture(deploy);
      await good.transfer(treasury.address, 1_000n * 10n ** 18n);
      expect(await good.balanceOf(treasury.address)).to.equal(1_000n * 10n ** 18n);
      expect(await good.isFeeExempt(owner.address)).to.equal(true);
    });
  });

  describe("the core mechanic: buy fees become tokenized HOOD", function () {
    it("routes half of swapped fees into HOOD held by the reserve", async function () {
      const { good, usdc, hoodx, pair, alice, treasury, reserve } = await loadFixture(deploy);

      const buyAmount = 1_000_000n * 10n ** 18n;
      await buy(good, pair, alice, buyAmount);

      const accrued = await good.balanceOf(good.target);
      const expectedUsdc = (accrued * RATE_GOOD_USDC) / 10n ** 18n;
      const expectedToReserve = expectedUsdc / 2n;
      const expectedToTreasury = expectedUsdc - expectedToReserve;
      const expectedHood = (expectedToReserve * RATE_USDC_HOOD) / 10n ** 18n;

      // A subsequent sell settles the accrued fees.
      await sell(good, alice, pair, 1_000n * 10n ** 18n);

      expect(await usdc.balanceOf(treasury.address)).to.equal(expectedToTreasury);
      expect(await hoodx.balanceOf(reserve.target)).to.equal(expectedHood);
      expect(await reserve.totalSettlementDeployed()).to.equal(expectedToReserve);
      expect(await reserve.totalEquityAcquired()).to.equal(expectedHood);
    });

    it("emits the full accounting trail", async function () {
      const { good, pair, alice, reserve } = await loadFixture(deploy);
      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);

      const accrued = await good.balanceOf(good.target);
      const usdcOut = (accrued * RATE_GOOD_USDC) / 10n ** 18n;
      const toReserve = usdcOut / 2n;

      await expect(sell(good, alice, pair, 1_000n * 10n ** 18n))
        .to.emit(good, "FeesProcessed")
        .withArgs(accrued, usdcOut, toReserve, usdcOut - toReserve)
        .and.to.emit(reserve, "CapitalDeployed");
    });

    it("honours a reconfigured split", async function () {
      const { good, usdc, hoodx, pair, alice, treasury, reserve } = await loadFixture(deploy);
      await good.setReserveBps(10_000n); // 100% to the HOOD reserve

      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);
      const accrued = await good.balanceOf(good.target);
      const expectedUsdc = (accrued * RATE_GOOD_USDC) / 10n ** 18n;

      await sell(good, alice, pair, 1_000n * 10n ** 18n);

      expect(await usdc.balanceOf(treasury.address)).to.equal(0n);
      expect(await reserve.totalSettlementDeployed()).to.equal(expectedUsdc);
      expect(await hoodx.balanceOf(reserve.target))
        .to.equal((expectedUsdc * RATE_USDC_HOOD) / 10n ** 18n);
    });

    it("reports cost basis in settlement units per whole share", async function () {
      const { good, pair, alice, reserve } = await loadFixture(deploy);
      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);
      await sell(good, alice, pair, 1_000n * 10n ** 18n);

      // The mock prices HOODx at $100, so cost basis should be 100 USDC (6 decimals).
      expect(await reserve.averageCostBasis()).to.equal(100n * 10n ** 6n);
    });

    it("lets anyone settle accrued fees without waiting for a sell", async function () {
      const { good, hoodx, pair, alice, bob, reserve } = await loadFixture(deploy);
      await good.setAutoProcessFees(false);
      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);

      expect(await hoodx.balanceOf(reserve.target)).to.equal(0n);
      await good.connect(bob).processFees();
      expect(await hoodx.balanceOf(reserve.target)).to.be.greaterThan(0n);
    });

    it("caps how much GOOD a single fee swap can sell", async function () {
      const { good, pair, alice } = await loadFixture(deploy);
      const cap = 10n ** 20n;
      await good.setFeeSwapConfig(1n, cap, 500n);

      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);
      const accrued = await good.balanceOf(good.target);
      expect(accrued).to.be.greaterThan(cap);

      await expect(good.processFees()).to.emit(good, "FeesProcessed")
        .withArgs(cap, (cap * RATE_GOOD_USDC) / 10n ** 18n, anyValueGte(0n), anyValueGte(0n));
    });
  });

  describe("failure of the HOOD venue never blocks trading", function () {
    it("keeps capital idle and lets anyone retry when the purchase reverts", async function () {
      const { good, usdc, hoodx, pair, alice, bob, reserve, adapter } = await loadFixture(deploy);
      const RevertingAdapter = await ethers.getContractFactory("RevertingAdapter");
      const bad = await RevertingAdapter.deploy(usdc.target, hoodx.target, false);
      await reserve.setAdapter(bad.target);

      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);
      // The trade must still succeed even though the HOOD venue is unreachable.
      await expect(sell(good, alice, pair, 1_000n * 10n ** 18n)).to.not.be.reverted;

      const stranded = await reserve.idleSettlement();
      expect(stranded).to.be.greaterThan(0n);
      expect(await reserve.totalEquityAcquired()).to.equal(0n);
      expect(await hoodx.balanceOf(reserve.target)).to.equal(0n);

      // Repointing at a working venue lets any caller deploy the stranded backlog.
      await reserve.setAdapter(adapter.target);
      await reserve.connect(bob).poke();

      expect(await reserve.idleSettlement()).to.equal(0n);
      expect(await reserve.totalSettlementDeployed()).to.equal(stranded);
      expect(await hoodx.balanceOf(reserve.target))
        .to.equal((stranded * RATE_USDC_HOOD) / 10n ** 18n);
    });

    it("skips deployment with a reason when the venue cannot even quote", async function () {
      const { good, usdc, hoodx, pair, alice, reserve } = await loadFixture(deploy);
      const RevertingAdapter = await ethers.getContractFactory("RevertingAdapter");
      const bad = await RevertingAdapter.deploy(usdc.target, hoodx.target, true);
      await reserve.setAdapter(bad.target);

      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);
      await expect(sell(good, alice, pair, 1_000n * 10n ** 18n))
        .to.emit(reserve, "DeploymentSkipped")
        .withArgs(anyValueGte(1n), "quote failed");
    });

    it("does not revert a trade when the fee swap itself fails", async function () {
      const { good, router, pair, alice } = await loadFixture(deploy);
      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);
      await router.setSwapsRevert(true);

      await expect(sell(good, alice, pair, 1_000n * 10n ** 18n))
        .to.emit(good, "FeeProcessingFailed");
      expect(await good.balanceOf(good.target)).to.be.greaterThan(0n);
    });

    it("does not revert a trade when the fee quote fails", async function () {
      const { good, router, pair, alice } = await loadFixture(deploy);
      await buy(good, pair, alice, 1_000_000n * 10n ** 18n);
      await router.setQuotesRevert(true);

      await expect(sell(good, alice, pair, 1_000n * 10n ** 18n))
        .to.emit(good, "FeeProcessingFailed").withArgs(anyValueGte(0n), "quote failed");
    });
  });

  describe("limits on owner power", function () {
    it("rejects any fee above the immutable cap", async function () {
      const { good } = await loadFixture(deploy);
      await expect(good.setTaxes(501n, 500n))
        .to.be.revertedWithCustomError(good, "TaxAboveCap");
      await expect(good.setTaxes(500n, 501n))
        .to.be.revertedWithCustomError(good, "TaxAboveCap");
      await good.setTaxes(500n, 500n); // the cap itself is allowed
    });

    it("refuses to let the owner pull the reserve's backing", async function () {
      const { reserve, usdc, hoodx, owner } = await loadFixture(deploy);
      await expect(reserve.rescue(usdc.target, owner.address, 1n))
        .to.be.revertedWithCustomError(reserve, "ReserveAssetNotRescuable");
      await expect(reserve.rescue(hoodx.target, owner.address, 1n))
        .to.be.revertedWithCustomError(reserve, "ReserveAssetNotRescuable");
    });

    it("keeps prior backing locked after the adapter is repointed", async function () {
      const { reserve, usdc, hoodx, owner } = await loadFixture(deploy);
      const MockERC20 = await ethers.getContractFactory("MockERC20");
      const hoodx2 = await MockERC20.deploy("Tokenized HOOD v2", "HOODx2", 18);
      const DexEquityAdapter = await ethers.getContractFactory("DexEquityAdapter");
      const router = await (await ethers.getContractFactory("MockRouter")).deploy();
      const newAdapter = await DexEquityAdapter.deploy(
        router.target, usdc.target, hoodx2.target, ethers.ZeroAddress
      );
      await reserve.setAdapter(newAdapter.target);

      // The previously held equity must stay unrescuable.
      await expect(reserve.rescue(hoodx.target, owner.address, 1n))
        .to.be.revertedWithCustomError(reserve, "ReserveAssetNotRescuable");
    });

    it("refuses an adapter that spends the wrong settlement asset", async function () {
      const { reserve, hoodx } = await loadFixture(deploy);
      const MockERC20 = await ethers.getContractFactory("MockERC20");
      const dai = await MockERC20.deploy("Dai", "DAI", 18);
      const router = await (await ethers.getContractFactory("MockRouter")).deploy();
      const DexEquityAdapter = await ethers.getContractFactory("DexEquityAdapter");
      const mismatched = await DexEquityAdapter.deploy(
        router.target, dai.target, hoodx.target, ethers.ZeroAddress
      );
      await expect(reserve.setAdapter(mismatched.target))
        .to.be.revertedWithCustomError(reserve, "AdapterAssetMismatch");
    });

    it("refuses to let the owner take accrued fees off the token", async function () {
      const { good, owner } = await loadFixture(deploy);
      await expect(good.rescue(good.target, owner.address, 1n))
        .to.be.revertedWithCustomError(good, "CannotRescueOwnToken");
    });

    it("gates configuration behind the owner", async function () {
      const { good, alice } = await loadFixture(deploy);
      await expect(good.connect(alice).setTaxes(0n, 0n))
        .to.be.revertedWithCustomError(good, "OwnableUnauthorizedAccount");
      await expect(good.connect(alice).setReserveBps(0n))
        .to.be.revertedWithCustomError(good, "OwnableUnauthorizedAccount");
    });

    it("has no blacklist or transfer pause", async function () {
      const { good } = await loadFixture(deploy);
      const names = good.interface.fragments.map((f) => f.name || "");
      for (const forbidden of ["blacklist", "setBlacklist", "pause", "unpause", "setTrading"]) {
        expect(names).to.not.include(forbidden);
      }
    });
  });
});

// Loose matcher for values whose exact size is not what the assertion is about.
function anyValueGte(min) {
  return (v) => BigInt(v) >= min;
}

describe("Goodhood — regression guards", function () {
  async function deployMinimal() {
    const [owner, treasury, pair, alice] = await ethers.getSigners();
    const MockERC20 = await ethers.getContractFactory("MockERC20");
    const usdc = await MockERC20.deploy("USD Coin", "USDC", 6);
    const hoodx = await MockERC20.deploy("Tokenized HOOD", "HOODx", 18);
    const router = await (await ethers.getContractFactory("MockRouter")).deploy();
    const reserve = await (await ethers.getContractFactory("HoodReserve"))
      .deploy(owner.address, usdc.target, ethers.ZeroAddress);
    const adapter = await (await ethers.getContractFactory("DexEquityAdapter"))
      .deploy(router.target, usdc.target, hoodx.target, ethers.ZeroAddress);
    await reserve.setAdapter(adapter.target);
    const good = await (await ethers.getContractFactory("GoodhoodToken"))
      .deploy(owner.address, treasury.address, router.target, usdc.target,
              reserve.target, SUPPLY);
    await reserve.setFunder(good.target);
    await good.setAmmPair(pair.address, true);
    await router.setRate(good.target, usdc.target, RATE_GOOD_USDC);
    await router.setRate(usdc.target, hoodx.target, RATE_USDC_HOOD);
    await good.transfer(pair.address, 100_000_000n * 10n ** 18n);
    return { owner, treasury, pair, alice, usdc, hoodx, router, reserve, good };
  }

  it("does not emit a no-op swap when there are no fees to process", async function () {
    const { good, pair, alice } = await loadFixture(deployMinimal);
    // Threshold of zero would otherwise make every sell attempt a zero-size swap.
    await good.setFeeSwapConfig(0n, 10n ** 24n, 500n);
    await good.setTaxes(0n, 0n);

    await expect(good.connect(pair).transfer(alice.address, 10n ** 18n))
      .to.not.emit(good, "FeesProcessed");
    await expect(good.connect(alice).transfer(pair.address, 10n ** 17n))
      .to.not.emit(good, "FeesProcessed");
  });

  it("treats a newly assigned treasury as fee exempt", async function () {
    const { good, alice } = await loadFixture(deployMinimal);
    expect(await good.isFeeExempt(alice.address)).to.equal(false);
    await expect(good.setTreasury(alice.address))
      .to.emit(good, "FeeExemptUpdated").withArgs(alice.address, true);
    expect(await good.isFeeExempt(alice.address)).to.equal(true);
  });

  it("still routes fees correctly after the treasury changes", async function () {
    const { good, usdc, pair, alice, owner } = await loadFixture(deployMinimal);
    await good.setTreasury(owner.address);

    await good.connect(pair).transfer(alice.address, 1_000_000n * 10n ** 18n);
    const accrued = await good.balanceOf(good.target);
    const expectedUsdc = (accrued * RATE_GOOD_USDC) / 10n ** 18n;

    await good.processFees();
    expect(await usdc.balanceOf(owner.address)).to.equal(expectedUsdc - expectedUsdc / 2n);
  });
});
