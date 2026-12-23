<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Adds:
 * 1. `products.last_delivery_date` (optional supplier delivery date on inventory items)
 * 2. `transactions.delivery_date` & `transactions.delivery_status` (optional customer delivery scheduling)
 * 3. `stock_movements` table (tracks supplier deliveries and manual stock adjustments so
 *    Beginning & Ending stock per period can be computed accurately).
 *
 * Strictly additive and nullable where applicable: never modifies existing rows.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('products', function (Blueprint $table) {
            if (!Schema::hasColumn('products', 'last_delivery_date')) {
                $table->date('last_delivery_date')->nullable()->after('stock');
            }
        });

        Schema::table('transactions', function (Blueprint $table) {
            if (!Schema::hasColumn('transactions', 'delivery_date')) {
                $table->date('delivery_date')->nullable()->after('date');
            }
            if (!Schema::hasColumn('transactions', 'delivery_status')) {
                $table->string('delivery_status', 20)->nullable()->after('delivery_date');
            }
            $table->index(['user_id', 'delivery_date'], 'idx_transactions_user_delivery_date');
        });

        if (!Schema::hasTable('stock_movements')) {
            Schema::create('stock_movements', function (Blueprint $table) {
                $table->id();
                $table->foreignId('user_id')->constrained()->cascadeOnDelete();
                $table->foreignId('product_id')->constrained()->cascadeOnDelete();
                $table->string('type', 24)->default('delivery'); // 'delivery' | 'adjustment'
                $table->decimal('quantity', 12, 3); // signed delta (+ restock/add, - deduction)
                $table->decimal('stock_before', 12, 3)->nullable();
                $table->decimal('stock_after', 12, 3)->nullable();
                $table->decimal('unit_cost', 12, 2)->nullable();
                $table->string('supplier_name', 150)->nullable();
                $table->date('delivery_date');
                $table->string('notes', 500)->nullable();
                $table->timestamps();

                $table->index(['user_id', 'delivery_date'], 'idx_stock_movements_user_date');
                $table->index(['user_id', 'product_id', 'delivery_date'], 'idx_stock_movements_user_prod_date');
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('stock_movements');

        Schema::table('transactions', function (Blueprint $table) {
            $table->dropIndex('idx_transactions_user_delivery_date');
            if (Schema::hasColumn('transactions', 'delivery_status')) {
                $table->dropColumn('delivery_status');
            }
            if (Schema::hasColumn('transactions', 'delivery_date')) {
                $table->dropColumn('delivery_date');
            }
        });

        Schema::table('products', function (Blueprint $table) {
            if (Schema::hasColumn('products', 'last_delivery_date')) {
                $table->dropColumn('last_delivery_date');
            }
        });
    }
};
