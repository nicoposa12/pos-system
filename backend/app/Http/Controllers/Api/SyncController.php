<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Debt;
use App\Models\Product;
use App\Models\Transaction;
use App\Models\TransactionItem;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;

class SyncController extends Controller
{
    /**
     * Fast lightweight sync status & change-detection hashes.
     * Allows mobile clients to detect changes in real-time with minimal latency and bandwidth.
     * Executes all three table aggregates in a single SQL round-trip to Neon PostgreSQL.
     */
    public function status(Request $request)
    {
        $userId = (int) $request->user()->id;

        $row = DB::selectOne(
            'SELECT
                (SELECT MAX(updated_at) FROM products WHERE user_id = ?) AS p_latest,
                (SELECT COUNT(*) FROM products WHERE user_id = ?) AS p_total,
                (SELECT MAX(updated_at) FROM transactions WHERE user_id = ?) AS t_latest,
                (SELECT COUNT(*) FROM transactions WHERE user_id = ?) AS t_total,
                (SELECT MAX(updated_at) FROM debts WHERE user_id = ?) AS d_latest,
                (SELECT COUNT(*) FROM debts WHERE user_id = ?) AS d_total',
            [$userId, $userId, $userId, $userId, $userId, $userId]
        );

        return response()->json([
            'products_version' => md5(($row->p_latest ?? '') . '|' . ($row->p_total ?? 0)),
            'transactions_version' => md5(($row->t_latest ?? '') . '|' . ($row->t_total ?? 0)),
            'debts_version' => md5(($row->d_latest ?? '') . '|' . ($row->d_total ?? 0)),
            'timestamp' => now()->toIso8601String(),
        ]);
    }

    /**
     * Batch sync offline transactions from Flutter SQLite to PostgreSQL.
     */
    public function syncOfflineTransactions(Request $request)
    {
        $validated = $request->validate([
            'transactions' => 'required|array',
            'transactions.*.client_id' => 'required', // local sqlite id
            'transactions.*.total_amount' => 'required|numeric',
            'transactions.*.discount' => 'nullable|numeric',
            'transactions.*.cash_received' => 'nullable|numeric',
            'transactions.*.change_amount' => 'nullable|numeric',
            'transactions.*.payment_method' => 'required|string',
            'transactions.*.date' => 'required|string',
            'transactions.*.delivery_date' => 'nullable|date',
            'transactions.*.delivery_status' => 'nullable|string|in:scheduled,delivered',
            'transactions.*.customer_name' => 'nullable|string',
            'transactions.*.items' => 'required|array',
            'transactions.*.items.*.product_id' => 'required|integer',
            'transactions.*.items.*.quantity' => 'required|numeric|min:0.001',
            'transactions.*.items.*.subtotal' => 'required|numeric',
            'transactions.*.items.*.variant_name' => 'nullable|string|max:255',
            'transactions.*.items.*.unit_cost' => 'nullable|numeric|min:0',
        ]);

        $userId = $request->user()->id;
        $syncedMapping = [];

        // Secure multi-tenant scoping: ensure products belong strictly to this user
        $allProductIds = [];
        foreach ($validated['transactions'] as $tx) {
            foreach ($tx['items'] as $it) {
                $allProductIds[] = $it['product_id'];
            }
        }
        $productsById = Product::whereIn('id', array_unique($allProductIds))
            ->where('user_id', $userId)
            ->get()
            ->keyBy('id');

        DB::transaction(function () use ($validated, $userId, $productsById, &$syncedMapping) {
            foreach ($validated['transactions'] as $txData) {
                $validItems = array_filter($txData['items'], function ($item) use ($productsById) {
                    return $productsById->has($item['product_id']);
                });

                if (empty($validItems)) {
                    continue;
                }

                // Create transaction
                $txDeliveryDate = !empty($txData['delivery_date'])
                    ? Carbon::parse($txData['delivery_date'])->toDateString()
                    : null;
                $tx = Transaction::create([
                    'user_id' => $userId,
                    'total_amount' => $txData['total_amount'],
                    'discount' => $txData['discount'] ?? 0.0,
                    'cash_received' => $txData['cash_received'] ?? 0.0,
                    'change_amount' => $txData['change_amount'] ?? 0.0,
                    'payment_method' => $txData['payment_method'],
                    'date' => $txData['date'],
                    'delivery_date' => $txDeliveryDate,
                    'delivery_status' => $txDeliveryDate !== null
                        ? ($txData['delivery_status'] ?? 'scheduled')
                        : null,
                ]);

                // Create items & deduct stock
                foreach ($validItems as $item) {
                    $product = $productsById->get($item['product_id']);
                    $qty = (float) $item['quantity'];
                    $unitSellingPrice = $qty > 0 ? ((float) $item['subtotal'] / $qty) : 0.0;
                    $unitCost = array_key_exists('unit_cost', $item) && $item['unit_cost'] !== null
                        ? round((float) $item['unit_cost'], 2)
                        : $product?->resolveUnitCostForSellingPrice(
                            $unitSellingPrice,
                            $item['variant_name'] ?? null
                        );

                    TransactionItem::create([
                        'transaction_id' => $tx->id,
                        'product_id' => $item['product_id'],
                        'quantity' => $item['quantity'],
                        'subtotal' => $item['subtotal'],
                        'unit_cost' => $unitCost,
                    ]);

                    Product::where('id', $item['product_id'])
                        ->where('user_id', $userId)
                        ->decrement('stock', $item['quantity']);
                }

                // If debt or pending
                if (in_array(strtolower($txData['payment_method']), ['debt', 'pending'])) {
                    Debt::create([
                        'user_id' => $userId,
                        'transaction_id' => $tx->id,
                        'customer_name' => !empty($txData['customer_name']) ? $txData['customer_name'] : 'Walk-in Customer',
                        'amount' => $txData['total_amount'],
                        'paid_amount' => $txData['cash_received'] ?? 0.0,
                        'status' => (($txData['cash_received'] ?? 0.0) >= $txData['total_amount']) ? 'paid' : 'pending',
                        'date' => $txData['date'],
                    ]);
                }

                $syncedMapping[] = [
                    'client_id' => $txData['client_id'],
                    'server_id' => $tx->id,
                    'order_number' => $tx->order_number,
                ];
            }
        });

        return response()->json([
            'message' => 'Batch sync completed successfully',
            'synced' => $syncedMapping,
        ]);
    }

    /**
     * Batch sync offline created/updated products from Flutter SQLite to PostgreSQL.
     */
    public function syncOfflineProducts(Request $request)
    {
        $validated = $request->validate([
            'products' => 'required|array',
            'products.*.client_id' => 'required',
            'products.*.name' => 'required|string|max:255',
            'products.*.price' => 'required|numeric|min:0',
            'products.*.cost_price' => 'nullable|numeric|min:0',
            'products.*.stock' => 'required|numeric|min:0',
            'products.*.last_delivery_date' => 'nullable|date',
            'products.*.unit' => 'nullable|string|max:20',
            'products.*.category' => 'nullable|string|max:100',
            'products.*.barcode' => 'nullable|string|max:100',
            'products.*.variants' => 'nullable',
        ]);

        $userId = $request->user()->id;
        $syncedMapping = [];

        DB::transaction(function () use ($validated, $userId, &$syncedMapping) {
            foreach ($validated['products'] as $pData) {
                // Find existing product by barcode (if non-empty) or by exact name for this user
                $existing = Product::where('user_id', $userId)
                    ->where(function ($q) use ($pData) {
                        if (!empty($pData['barcode'])) {
                            $q->where('barcode', $pData['barcode'])
                              ->orWhere('name', $pData['name']);
                        } else {
                            $q->where('name', $pData['name']);
                        }
                    })
                    ->first();

                if ($existing) {
                    $existing->update([
                        'price' => $pData['price'],
                        'cost_price' => array_key_exists('cost_price', $pData)
                            ? $pData['cost_price']
                            : $existing->cost_price,
                        'stock' => $pData['stock'],
                        'last_delivery_date' => array_key_exists('last_delivery_date', $pData)
                            ? (!empty($pData['last_delivery_date'])
                                ? Carbon::parse($pData['last_delivery_date'])->toDateString()
                                : null)
                            : $existing->last_delivery_date,
                        'category' => $pData['category'] ?? $existing->category,
                        'barcode' => $pData['barcode'] ?? $existing->barcode,
                        'variants' => is_string($pData['variants'] ?? null)
                            ? json_decode($pData['variants'], true)
                            : ($pData['variants'] ?? $existing->variants),
                    ]);

                    $syncedMapping[] = [
                        'client_id' => $pData['client_id'],
                        'server_id' => $existing->id,
                        'image_path' => $existing->image_path,
                    ];
                } else {
                    $product = Product::create([
                        'user_id' => $userId,
                        'name' => $pData['name'],
                        'price' => $pData['price'],
                        'cost_price' => $pData['cost_price'] ?? null,
                        'stock' => $pData['stock'],
                        'last_delivery_date' => !empty($pData['last_delivery_date'])
                            ? Carbon::parse($pData['last_delivery_date'])->toDateString()
                            : null,
                        'category' => $pData['category'] ?? null,
                        'barcode' => $pData['barcode'] ?? null,
                        'variants' => is_string($pData['variants'] ?? null)
                            ? json_decode($pData['variants'], true)
                            : ($pData['variants'] ?? null),
                    ]);

                    $syncedMapping[] = [
                        'client_id' => $pData['client_id'],
                        'server_id' => $product->id,
                        'image_path' => null,
                    ];
                }
            }
        });

        return response()->json([
            'message' => 'Products batch synced successfully',
            'synced' => $syncedMapping,
        ]);
    }
}
