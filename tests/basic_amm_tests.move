#[test_only]
module basic_amm::amm_tests;

use basic_amm::amm::{Self, Pool, LPToken, PoolCap};
use sui::balance;
use sui::coin::{Self, Coin};
use sui::test_scenario::{Self as test, Scenario, next_tx, ctx};
use sui::test_utils::assert_eq;

// Test tokens
public struct TokenA has drop {}
public struct TokenB has drop {}

const ADMIN: address = @0xAD;
const USER1: address = @0x1;
const USER2: address = @0x2;

// Helper function to create test coins
fun mint_coin<T>(amount: u64, ctx: &mut sui::tx_context::TxContext): Coin<T> {
    coin::from_balance(balance::create_for_testing<T>(amount), ctx)
}

#[test]
fun test_init_and_create_pool() {
    let mut scenario = test::begin(ADMIN);

    // Initialize the module
    {
        amm::init_for_testing(ctx(&mut scenario));
    };

    // Admin creates a pool
    next_tx(&mut scenario, ADMIN);
    {
        let cap = test::take_from_sender<PoolCap>(&scenario);
        let token_a = mint_coin<TokenA>(1000, ctx(&mut scenario));
        let token_b = mint_coin<TokenB>(2000, ctx(&mut scenario));

        amm::create_pool<TokenA, TokenB>(&cap, token_a, token_b, ctx(&mut scenario));
        test::return_to_sender(&scenario, cap);
    };

    // Verify pool was created and LP tokens minted
    next_tx(&mut scenario, ADMIN);
    {
        let pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let lp_token = test::take_from_sender<LPToken<TokenA, TokenB>>(&scenario);

        let (reserve_a, reserve_b) = amm::get_reserves(&pool);
        assert_eq(reserve_a, 1000);
        assert_eq(reserve_b, 2000);

        let lp_supply = amm::get_lp_supply(&pool);
        let lp_amount = amm::lp_token_amount(&lp_token);

        // Initial LP supply should be sqrt(1000 * 2000) = sqrt(2,000,000) ≈ 1414
        assert_eq(lp_supply, 1414);
        assert_eq(lp_amount, 1414);

        test::return_shared(pool);
        test::return_to_sender(&scenario, lp_token);
    };

    test::end(scenario);
}

#[test]
fun test_add_liquidity() {
    let mut scenario = test::begin(ADMIN);

    // Setup: Create pool
    setup_pool(&mut scenario);

    // User1 adds liquidity
    next_tx(&mut scenario, USER1);
    {
        let mut pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let token_a = mint_coin<TokenA>(500, ctx(&mut scenario));
        let token_b = mint_coin<TokenB>(1000, ctx(&mut scenario));

        let (reserve_a_before, reserve_b_before) = amm::get_reserves(&pool);
        let lp_supply_before = amm::get_lp_supply(&pool);

        amm::add_liquidity(&mut pool, token_a, token_b, ctx(&mut scenario));

        let (reserve_a_after, reserve_b_after) = amm::get_reserves(&pool);
        let lp_supply_after = amm::get_lp_supply(&pool);

        // Reserves should increase
        assert!(reserve_a_after > reserve_a_before, 0);
        assert!(reserve_b_after > reserve_b_before, 0);
        assert!(lp_supply_after > lp_supply_before, 0);

        test::return_shared(pool);
    };

    // Verify LP tokens were minted to user
    next_tx(&mut scenario, USER1);
    {
        let lp_token = test::take_from_sender<LPToken<TokenA, TokenB>>(&scenario);
        let lp_amount = amm::lp_token_amount(&lp_token);
        assert!(lp_amount > 0, 0);
        test::return_to_sender(&scenario, lp_token);
    };

    test::end(scenario);
}

#[test]
fun test_swap_a_to_b() {
    let mut scenario = test::begin(ADMIN);

    // Setup: Create pool
    setup_pool(&mut scenario);

    // User1 swaps TokenA for TokenB
    next_tx(&mut scenario, USER1);
    {
        let mut pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let token_a = mint_coin<TokenA>(100, ctx(&mut scenario));

        let (reserve_a_before, reserve_b_before) = amm::get_reserves(&pool);

        // Calculate expected output
        let expected_out = amm::calculate_swap_output(100, reserve_a_before, reserve_b_before);

        amm::swap_a_to_b(&mut pool, token_a, 0, ctx(&mut scenario));

        let (reserve_a_after, reserve_b_after) = amm::get_reserves(&pool);

        // Verify reserves changed correctly
        assert_eq(reserve_a_after, reserve_a_before + 100);
        assert_eq(reserve_b_after, reserve_b_before - expected_out);

        test::return_shared(pool);
    };

    // Verify user received TokenB
    next_tx(&mut scenario, USER1);
    {
        let received_coins = test::take_from_sender<Coin<TokenB>>(&scenario);
        assert!(coin::value(&received_coins) > 0, 0);
        test::return_to_sender(&scenario, received_coins);
    };

    test::end(scenario);
}

#[test]
fun test_swap_b_to_a() {
    let mut scenario = test::begin(ADMIN);

    // Setup: Create pool
    setup_pool(&mut scenario);

    // User1 swaps TokenB for TokenA
    next_tx(&mut scenario, USER1);
    {
        let mut pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let token_b = mint_coin<TokenB>(200, ctx(&mut scenario));

        let (reserve_a_before, reserve_b_before) = amm::get_reserves(&pool);

        // Calculate expected output
        let expected_out = amm::calculate_swap_output(200, reserve_b_before, reserve_a_before);

        amm::swap_b_to_a(&mut pool, token_b, 0, ctx(&mut scenario));

        let (reserve_a_after, reserve_b_after) = amm::get_reserves(&pool);

        // Verify reserves changed correctly
        assert_eq(reserve_b_after, reserve_b_before + 200);
        assert_eq(reserve_a_after, reserve_a_before - expected_out);

        test::return_shared(pool);
    };

    // Verify user received TokenA
    next_tx(&mut scenario, USER1);
    {
        let received_coins = test::take_from_sender<Coin<TokenA>>(&scenario);
        assert!(coin::value(&received_coins) > 0, 0);
        test::return_to_sender(&scenario, received_coins);
    };

    test::end(scenario);
}

#[test]
fun test_remove_liquidity() {
    let mut scenario = test::begin(ADMIN);

    // Setup: Create pool and add liquidity
    setup_pool(&mut scenario);

    // User1 adds liquidity first
    next_tx(&mut scenario, USER1);
    {
        let mut pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let token_a = mint_coin<TokenA>(500, ctx(&mut scenario));
        let token_b = mint_coin<TokenB>(1000, ctx(&mut scenario));

        amm::add_liquidity(&mut pool, token_a, token_b, ctx(&mut scenario));
        test::return_shared(pool);
    };

    // User1 removes liquidity
    next_tx(&mut scenario, USER1);
    {
        let mut pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let lp_token = test::take_from_sender<LPToken<TokenA, TokenB>>(&scenario);

        let (reserve_a_before, reserve_b_before) = amm::get_reserves(&pool);
        let lp_supply_before = amm::get_lp_supply(&pool);
        let lp_amount = amm::lp_token_amount(&lp_token);

        amm::remove_liquidity(&mut pool, lp_token, ctx(&mut scenario));

        let (reserve_a_after, reserve_b_after) = amm::get_reserves(&pool);
        let lp_supply_after = amm::get_lp_supply(&pool);

        // Reserves and LP supply should decrease
        assert!(reserve_a_after < reserve_a_before, 0);
        assert!(reserve_b_after < reserve_b_before, 0);
        assert_eq(lp_supply_after, lp_supply_before - lp_amount);

        test::return_shared(pool);
    };

    // Verify user received both tokens back
    next_tx(&mut scenario, USER1);
    {
        let token_a = test::take_from_sender<Coin<TokenA>>(&scenario);
        let token_b = test::take_from_sender<Coin<TokenB>>(&scenario);

        assert!(coin::value(&token_a) > 0, 0);
        assert!(coin::value(&token_b) > 0, 0);

        test::return_to_sender(&scenario, token_a);
        test::return_to_sender(&scenario, token_b);
    };

    test::end(scenario);
}

#[test]
fun test_constant_product_invariant() {
    let mut scenario = test::begin(ADMIN);

    // Setup: Create pool
    setup_pool(&mut scenario);

    next_tx(&mut scenario, USER1);
    {
        let mut pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let (reserve_a_initial, reserve_b_initial) = amm::get_reserves(&pool);
        let k_initial = reserve_a_initial * reserve_b_initial;

        // Perform a swap
        let token_a = mint_coin<TokenA>(50, ctx(&mut scenario));
        amm::swap_a_to_b(&mut pool, token_a, 0, ctx(&mut scenario));

        let (reserve_a_after, reserve_b_after) = amm::get_reserves(&pool);
        let k_after = reserve_a_after * reserve_b_after;

        // K should remain approximately constant (may have small rounding differences)
        assert!(k_after >= k_initial, 0);

        test::return_shared(pool);
    };

    test::end(scenario);
}

#[test]
#[expected_failure(abort_code = basic_amm::amm::EZeroAmount)]
fun test_create_pool_with_zero_amount() {
    let mut scenario = test::begin(ADMIN);

    {
        amm::init_for_testing(ctx(&mut scenario));
    };

    next_tx(&mut scenario, ADMIN);
    {
        let cap = test::take_from_sender<PoolCap>(&scenario);
        let token_a = mint_coin<TokenA>(0, ctx(&mut scenario)); // Zero amount
        let token_b = mint_coin<TokenB>(1000, ctx(&mut scenario));

        amm::create_pool<TokenA, TokenB>(&cap, token_a, token_b, ctx(&mut scenario));
        test::return_to_sender(&scenario, cap);
    };

    test::end(scenario);
}

#[test]
#[expected_failure(abort_code = basic_amm::amm::EZeroAmount)]
fun test_swap_with_zero_amount() {
    let mut scenario = test::begin(ADMIN);

    setup_pool(&mut scenario);

    next_tx(&mut scenario, USER1);
    {
        let mut pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let token_a = mint_coin<TokenA>(0, ctx(&mut scenario)); // Zero amount

        amm::swap_a_to_b(&mut pool, token_a, 0, ctx(&mut scenario));
        test::return_shared(pool);
    };

    test::end(scenario);
}

#[test]
#[expected_failure(abort_code = basic_amm::amm::ESlippageTooHigh)]
fun test_swap_slippage_protection() {
    let mut scenario = test::begin(ADMIN);

    setup_pool(&mut scenario);

    next_tx(&mut scenario, USER1);
    {
        let mut pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let token_a = mint_coin<TokenA>(100, ctx(&mut scenario));

        let (reserve_a, reserve_b) = amm::get_reserves(&pool);
        let expected_out = amm::calculate_swap_output(100, reserve_a, reserve_b);

        // Set min_out higher than expected output
        amm::swap_a_to_b(&mut pool, token_a, expected_out + 100, ctx(&mut scenario));
        test::return_shared(pool);
    };

    test::end(scenario);
}

#[test]
fun test_calculate_swap_output_function() {
    // Test the pure calculation function
    let amount_in = 100u64;
    let reserve_in = 1000u64;
    let reserve_out = 2000u64;

    let expected_out = (amount_in * reserve_out) / (reserve_in + amount_in);
    let calculated_out = amm::calculate_swap_output(amount_in, reserve_in, reserve_out);

    assert_eq(calculated_out, expected_out);

    // Verify the formula: (100 * 2000) / (1000 + 100) = 200000 / 1100 ≈ 181
    assert_eq(calculated_out, 181);
}

#[test]
fun test_price_impact() {
    let mut scenario = test::begin(ADMIN);

    setup_pool(&mut scenario);

    next_tx(&mut scenario, USER1);
    {
        let pool = test::take_shared<Pool<TokenA, TokenB>>(&scenario);
        let (reserve_a, reserve_b) = amm::get_reserves(&pool);

        // Small trade
        let small_out = amm::calculate_swap_output(10, reserve_a, reserve_b);
        let small_price = (10 * 1000) / small_out; // Price per token * 1000 for precision

        // Large trade
        let large_out = amm::calculate_swap_output(100, reserve_a, reserve_b);
        let large_price = (100 * 1000) / large_out;

        // Large trades should have worse price (higher price per token)
        assert!(large_price > small_price, 0);

        test::return_shared(pool);
    };

    test::end(scenario);
}

// Helper function to setup a basic pool for testing
fun setup_pool(scenario: &mut Scenario) {
    // Initialize module
    {
        amm::init_for_testing(ctx(scenario));
    };

    // Create pool
    next_tx(scenario, ADMIN);
    {
        let cap = test::take_from_sender<PoolCap>(scenario);
        let token_a = mint_coin<TokenA>(1000, ctx(scenario));
        let token_b = mint_coin<TokenB>(2000, ctx(scenario));

        amm::create_pool<TokenA, TokenB>(&cap, token_a, token_b, ctx(scenario));
        test::return_to_sender(scenario, cap);
    };
}
