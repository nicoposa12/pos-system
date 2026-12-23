<?php

namespace Tests\Feature;

use App\Models\Product;
use App\Models\StockMovement;
use App\Models\Transaction;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Hash;
use Tests\TestCase;

class DeliveryAndStockMovementTest extends TestCase
{
    use RefreshDatabase;

    private function createStoreUser(string $username = 'deliverystore'): User
    {
        return User::create([
            'username' => $username,
            'full_name' => 'Delivery Test Store',
            'email' => "{$username}@example.com",
            'password' => Hash::make('password123'),
            'role' => 'client',
            'is_active' => true,
        ]);
    }

    public function test_product_persists_and_clears_last_delivery_date(): void
    {
        $user = $this->createStoreUser();

        $createRes = $this->actingAs($user, 'sanctum')->postJson('/api/products', [
            'name' => 'Mineral Water',
            'category' => 'Drinks',
            'price' => 20.00,
            'cost_price' => 12.00,
            'stock' => 24,
            'last_delivery_date' => '2026-12-20',
            'unit' => 'bottle',
        ]);

        $createRes->assertStatus(201)
            ->assertJsonPath('product.last_delivery_date', '2026-12-20');

        $productId = $createRes->json('product.id');

        // Creating a product does NOT generate a stock_movement row (initial stock is beginning balance)
        $this->assertDatabaseCount('stock_movements', 0);

        // Update date
        $this->actingAs($user, 'sanctum')->putJson("/api/products/{$productId}", [
            'last_delivery_date' => '2026-12-22',
        ])->assertStatus(200)
            ->assertJsonPath('product.last_delivery_date', '2026-12-22');

        // Clear date explicitly
        $this->actingAs($user, 'sanctum')->putJson("/api/products/{$productId}", [
            'last_delivery_date' => null,
        ])->assertStatus(200)
            ->assertJsonPath('product.last_delivery_date', null);
    }

    public function test_manual_stock_edit_automatically_logs_adjustment_movement(): void
    {
        $user = $this->createStoreUser('adjstore');

        $product = Product::create([
            'user_id' => $user->id,
            'name' => 'Cooking Oil',
            'category' => 'Essentials',
            'price' => 85.00,
            'cost_price' => 68.00,
            'stock' => 20.0,
            'unit' => 'bottle',
        ]);

        // Manual upward adjustment: 20 -> 25 (+5)
        $this->actingAs($user, 'sanctum')->putJson("/api/products/{$product->id}", [
            'stock' => 25.0,
        ])->assertStatus(200);

        $this->assertDatabaseHas('stock_movements', [
            'user_id' => $user->id,
            'product_id' => $product->id,
            'type' => 'adjustment',
            'quantity' => 5.0,
            'stock_before' => 20.0,
            'stock_after' => 25.0,
        ]);

        // Manual downward adjustment: 25 -> 22 (-3)
        $this->actingAs($user, 'sanctum')->putJson("/api/products/{$product->id}", [
            'stock' => 22.0,
        ])->assertStatus(200);

        $this->assertDatabaseHas('stock_movements', [
            'user_id' => $user->id,
            'product_id' => $product->id,
            'type' => 'adjustment',
            'quantity' => -3.0,
            'stock_before' => 25.0,
            'stock_after' => 22.0,
        ]);

        // Editing price without changing stock must NOT log a movement
        $this->actingAs($user, 'sanctum')->putJson("/api/products/{$product->id}", [
            'price' => 90.0,
            'stock' => 22.0,
        ])->assertStatus(200);

        $this->assertEquals(2, StockMovement::where('product_id', $product->id)->count());
    }

    public function test_record_supplier_delivery_updates_stock_date_cost_and_enforces_tenant_isolation(): void
    {
        $userA = $this->createStoreUser('store_a');
        $userB = $this->createStoreUser('store_b');

        $productA = Product::create([
            'user_id' => $userA->id,
            'name' => 'Sugar 1kg',
            'category' => 'Groceries',
            'price' => 75.00,
            'cost_price' => 58.00,
            'stock' => 10.0,
            'unit' => 'kg',
        ]);

        // Record supplier delivery of +15.5 kg with updated unit cost
        $res = $this->actingAs($userA, 'sanctum')->postJson('/api/stock-movements', [
            'product_id' => $productA->id,
            'type' => 'delivery',
            'quantity' => 15.5,
            'delivery_date' => '2026-12-23',
            'unit_cost' => 60.50,
            'update_cost_price' => true,
            'supplier_name' => 'Metro Distributor',
            'notes' => 'Invoice #INV-901',
        ]);

        $res->assertStatus(201)
            ->assertJsonPath('movement.type', 'delivery')
            ->assertJsonPath('movement.quantity', 15.5)
            ->assertJsonPath('movement.stock_before', 10)
            ->assertJsonPath('movement.stock_after', 25.5)
            ->assertJsonPath('movement.delivery_date', '2026-12-23')
            ->assertJsonPath('movement.supplier_name', 'Metro Distributor')
            ->assertJsonPath('product.stock', 25.5)
            ->assertJsonPath('product.cost_price', 60.5)
            ->assertJsonPath('product.last_delivery_date', '2026-12-23');

        // Back-dated delivery must add stock without rolling back last_delivery_date
        $backdatedRes = $this->actingAs($userA, 'sanctum')->postJson('/api/stock-movements', [
            'product_id' => $productA->id,
            'type' => 'delivery',
            'quantity' => 4.5,
            'delivery_date' => '2026-12-18',
        ]);
        $backdatedRes->assertStatus(201)
            ->assertJsonPath('product.stock', 30)
            ->assertJsonPath('product.last_delivery_date', '2026-12-23');

        // Reject <= 0 delivery
        $this->actingAs($userA, 'sanctum')->postJson('/api/stock-movements', [
            'product_id' => $productA->id,
            'type' => 'delivery',
            'quantity' => 0,
            'delivery_date' => '2026-12-23',
        ])->assertStatus(422);

        // Reject adjustment resulting in negative stock
        $this->actingAs($userA, 'sanctum')->postJson('/api/stock-movements', [
            'product_id' => $productA->id,
            'type' => 'adjustment',
            'quantity' => -50,
            'delivery_date' => '2026-12-23',
        ])->assertStatus(422);

        // Tenant isolation: userB cannot log movement on userA's product
        $this->actingAs($userB, 'sanctum')->postJson('/api/stock-movements', [
            'product_id' => $productA->id,
            'type' => 'delivery',
            'quantity' => 5,
            'delivery_date' => '2026-12-23',
        ])->assertStatus(422);

        // GET /api/stock-movements returns only userA's movements and supports filters & ?since=
        $listA = $this->actingAs($userA, 'sanctum')->getJson('/api/stock-movements?type=delivery');
        $listA->assertStatus(200)->assertJsonCount(2, 'movements');

        $listB = $this->actingAs($userB, 'sanctum')->getJson('/api/stock-movements');
        $listB->assertStatus(200)->assertJsonCount(0, 'movements');

        $futureSince = now()->addMinutes(5)->toIso8601String();
        $deltaEmpty = $this->actingAs($userA, 'sanctum')->getJson(
            '/api/stock-movements?since=' . urlencode($futureSince)
        );
        $deltaEmpty->assertStatus(200)->assertJsonCount(0, 'movements');
    }

    public function test_customer_order_delivery_date_on_checkout_and_patch_updates(): void
    {
        $userA = $this->createStoreUser('orderdel_a');
        $userB = $this->createStoreUser('orderdel_b');

        $product = Product::create([
            'user_id' => $userA->id,
            'name' => 'Gallon Water',
            'category' => 'Drinks',
            'price' => 35.00,
            'cost_price' => 15.00,
            'stock' => 20.0,
            'unit' => 'pcs',
        ]);

        // Checkout with delivery_date defaults delivery_status to 'scheduled'
        $txRes = $this->actingAs($userA, 'sanctum')->postJson('/api/transactions', [
            'total_amount' => 70.00,
            'discount' => 0,
            'cash_received' => 100.00,
            'change_amount' => 30.00,
            'payment_method' => 'cash',
            'delivery_date' => '2026-12-25',
            'items' => [
                [
                    'product_id' => $product->id,
                    'quantity' => 2,
                    'subtotal' => 70.00,
                ],
            ],
        ]);

        $txRes->assertStatus(201)
            ->assertJsonPath('transaction.delivery_date', '2026-12-25')
            ->assertJsonPath('transaction.delivery_status', 'scheduled');

        $txId = $txRes->json('transaction.id');

        // Mark order as delivered
        $this->actingAs($userA, 'sanctum')
            ->patchJson("/api/transactions/{$txId}/delivery", [
                'delivery_status' => 'delivered',
            ])
            ->assertStatus(200)
            ->assertJsonPath('transaction.delivery_date', '2026-12-25')
            ->assertJsonPath('transaction.delivery_status', 'delivered');

        // Reschedule date
        $this->actingAs($userA, 'sanctum')
            ->patchJson("/api/transactions/{$txId}/delivery", [
                'delivery_date' => '2026-12-26',
                'delivery_status' => 'scheduled',
            ])
            ->assertStatus(200)
            ->assertJsonPath('transaction.delivery_date', '2026-12-26')
            ->assertJsonPath('transaction.delivery_status', 'scheduled');

        // Cross-tenant protection (403)
        $this->actingAs($userB, 'sanctum')
            ->patchJson("/api/transactions/{$txId}/delivery", [
                'delivery_status' => 'delivered',
            ])
            ->assertStatus(403);

        // Clear delivery date removes both date and status
        $this->actingAs($userA, 'sanctum')
            ->patchJson("/api/transactions/{$txId}/delivery", [
                'delivery_date' => null,
            ])
            ->assertStatus(200)
            ->assertJsonPath('transaction.delivery_date', null)
            ->assertJsonPath('transaction.delivery_status', null);

        $freshTx = Transaction::findOrFail($txId);
        $this->assertNull($freshTx->delivery_date);
        $this->assertNull($freshTx->delivery_status);
    }
}
