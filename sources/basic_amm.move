module basic_amm::amm;

use sui::balance::{Self, Balance};
use sui::coin::{Self, Coin};
use sui::math;

const EInsufficientLiquidity: u64 = 1;
const ESlippageTooHigh: u64 = 3;
const EZeroAmount: u64 = 4;

public struct Pool<phantom TokenA, phantom TokenB> has key, store {
    id: UID,
    reserve_a: Balance<TokenA>,
    reserve_b: Balance<TokenB>,
    lp_supply: u64,
}

public struct LPToken<phantom TokenA, phantom TokenB> has key, store {
    id: UID,
    amount: u64,
}

public struct PoolCap has key {
    id: UID,
}

fun init(ctx: &mut TxContext) {
    let cap = PoolCap {
        id: object::new(ctx),
    };
    transfer::transfer(cap, tx_context::sender(ctx));
}

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}

// Create a new liquidity pool
public entry fun create_pool<TokenA, TokenB>(
    _cap: &PoolCap,
    initial_a: Coin<TokenA>,
    initial_b: Coin<TokenB>,
    ctx: &mut TxContext,
) {
    let amount_a = coin::value(&initial_a);
    let amount_b = coin::value(&initial_b);

    assert!(amount_a > 0 && amount_b > 0, EZeroAmount);

    let lp_supply = math::sqrt(amount_a * amount_b);

    let pool = Pool<TokenA, TokenB> {
        id: object::new(ctx),
        reserve_a: coin::into_balance(initial_a),
        reserve_b: coin::into_balance(initial_b),
        lp_supply,
    };

    let lp_token = LPToken<TokenA, TokenB> {
        id: object::new(ctx),
        amount: lp_supply,
    };

    transfer::share_object(pool);
    transfer::transfer(lp_token, tx_context::sender(ctx));
}

// Add liquidity to existing pool
public entry fun add_liquidity<TokenA, TokenB>(
    pool: &mut Pool<TokenA, TokenB>,
    mut token_a: Coin<TokenA>,
    mut token_b: Coin<TokenB>,
    ctx: &mut TxContext,
) {
    let amount_a = coin::value(&token_a);
    let amount_b = coin::value(&token_b);

    assert!(amount_a > 0 && amount_b > 0, EZeroAmount);

    let reserve_a = balance::value(&pool.reserve_a);
    let reserve_b = balance::value(&pool.reserve_b);

    let optimal_a = (amount_b * reserve_a) / reserve_b;
    let optimal_b = (amount_a * reserve_b) / reserve_a;

    let (final_a, final_b) = if (optimal_a <= amount_a) {
        (optimal_a, amount_b)
    } else {
        (amount_a, optimal_b)
    };

    let lp_amount = math::min(
        (final_a * pool.lp_supply) / reserve_a,
        (final_b * pool.lp_supply) / reserve_b,
    );

    balance::join(
        &mut pool.reserve_a,
        coin::into_balance(
            coin::split(&mut token_a, final_a, ctx),
        ),
    );
    balance::join(
        &mut pool.reserve_b,
        coin::into_balance(
            coin::split(&mut token_b, final_b, ctx),
        ),
    );

    pool.lp_supply = pool.lp_supply + lp_amount;

    let lp_token = LPToken<TokenA, TokenB> {
        id: object::new(ctx),
        amount: lp_amount,
    };

    if (coin::value(&token_a) > 0) {
        transfer::public_transfer(token_a, tx_context::sender(ctx));
    } else {
        coin::destroy_zero(token_a);
    };

    if (coin::value(&token_b) > 0) {
        transfer::public_transfer(token_b, tx_context::sender(ctx));
    } else {
        coin::destroy_zero(token_b);
    };

    transfer::transfer(lp_token, tx_context::sender(ctx));
}

// Swap TokenA for TokenB
public entry fun swap_a_to_b<TokenA, TokenB>(
    pool: &mut Pool<TokenA, TokenB>,
    token_a: Coin<TokenA>,
    min_out: u64,
    ctx: &mut TxContext,
) {
    let amount_in = coin::value(&token_a);
    assert!(amount_in > 0, EZeroAmount);

    let reserve_a = balance::value(&pool.reserve_a);
    let reserve_b = balance::value(&pool.reserve_b);

    let amount_out = (amount_in * reserve_b) / (reserve_a + amount_in);

    assert!(amount_out >= min_out, ESlippageTooHigh);
    assert!(amount_out < reserve_b, EInsufficientLiquidity);

    balance::join(&mut pool.reserve_a, coin::into_balance(token_a));
    let output_balance = balance::split(&mut pool.reserve_b, amount_out);
    let output_coin = coin::from_balance(output_balance, ctx);

    transfer::public_transfer(output_coin, tx_context::sender(ctx));
}

// Swap TokenB for TokenA
public entry fun swap_b_to_a<TokenA, TokenB>(
    pool: &mut Pool<TokenA, TokenB>,
    token_b: Coin<TokenB>,
    min_out: u64,
    ctx: &mut TxContext,
) {
    let amount_in = coin::value(&token_b);
    assert!(amount_in > 0, EZeroAmount);

    let reserve_a = balance::value(&pool.reserve_a);
    let reserve_b = balance::value(&pool.reserve_b);

    let amount_out = (amount_in * reserve_a) / (reserve_b + amount_in);

    assert!(amount_out >= min_out, ESlippageTooHigh);
    assert!(amount_out < reserve_a, EInsufficientLiquidity);

    balance::join(&mut pool.reserve_b, coin::into_balance(token_b));
    let output_balance = balance::split(&mut pool.reserve_a, amount_out);
    let output_coin = coin::from_balance(output_balance, ctx);

    transfer::public_transfer(output_coin, tx_context::sender(ctx));
}

// Remove liquidity from pool
public entry fun remove_liquidity<TokenA, TokenB>(
    pool: &mut Pool<TokenA, TokenB>,
    lp_token: LPToken<TokenA, TokenB>,
    ctx: &mut TxContext,
) {
    let LPToken { id, amount } = lp_token;
    object::delete(id);

    assert!(amount > 0, EZeroAmount);
    assert!(amount <= pool.lp_supply, EInsufficientLiquidity);

    let reserve_a = balance::value(&pool.reserve_a);
    let reserve_b = balance::value(&pool.reserve_b);

    let amount_a = (amount * reserve_a) / pool.lp_supply;
    let amount_b = (amount * reserve_b) / pool.lp_supply;

    pool.lp_supply = pool.lp_supply - amount;

    let balance_a = balance::split(&mut pool.reserve_a, amount_a);
    let balance_b = balance::split(&mut pool.reserve_b, amount_b);

    let coin_a = coin::from_balance(balance_a, ctx);
    let coin_b = coin::from_balance(balance_b, ctx);

    transfer::public_transfer(coin_a, tx_context::sender(ctx));
    transfer::public_transfer(coin_b, tx_context::sender(ctx));
}

// View functions
public fun get_reserves<TokenA, TokenB>(pool: &Pool<TokenA, TokenB>): (u64, u64) {
    (balance::value(&pool.reserve_a), balance::value(&pool.reserve_b))
}

public fun get_lp_supply<TokenA, TokenB>(pool: &Pool<TokenA, TokenB>): u64 {
    pool.lp_supply
}

public fun lp_token_amount<TokenA, TokenB>(lp_token: &LPToken<TokenA, TokenB>): u64 {
    lp_token.amount
}

// Calculate swap output (view function)
public fun calculate_swap_output(amount_in: u64, reserve_in: u64, reserve_out: u64): u64 {
    (amount_in * reserve_out) / (reserve_in + amount_in)
}
