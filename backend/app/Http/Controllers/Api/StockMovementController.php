<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\Product;
use App\Models\StockMovement;
use App\Services\AuditLogger;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\Rule;

class StockMovementController extends Controller
{
    /**
     * List stock movements (supplier deliveries & manual stock adjustments)
     * scoped strictly to the authenticated store user.
     * Supports optional incremental `?since=` delta sync and filters.
     */
    public function index(Request $request)
    {
        $query = $request->user()->stockMovements()
            ->with('product:id,name,unit,category,stock')
            ->orderByDesc('delivery_date')
            ->orderByDesc('id');

        if ($request->filled('product_id')) {
            $query->where('product_id', (int) $request->input('product_id'));
        }

        if ($request->filled('type')) {
            $query->where('type', $request->input('type'));
        }

        if ($request->filled('from')) {
            $query->whereDate('delivery_date', '>=', $request->input('from'));
        }

        if ($request->filled('to')) {
            $query->whereDate('delivery_date', '<=', $request->input('to'));
        }

        if ($request->filled('since')) {
            $query->where('updated_at', '>', $request->input('since'));
        }

        $movements = $query->get();

        return response()->json([
            'movements' => $movements,
        ]);
    }

    /**
     * Record a supplier stock delivery (or stock adjustment) and update
     * product stock atomically.
     */
    public function store(Request $request)
    {
        $userId = $request->user()->id;

        $validated = $request->validate([
            'product_id' => [
                'required',
                'integer',
                Rule::exists('products', 'id')->where('user_id', $userId),
            ],
            'type' => 'nullable|string|in:delivery,adjustment',
            'quantity' => 'required|numeric',
            'delivery_date' => 'nullable|date',
            'unit_cost' => 'nullable|numeric|min:0',
            'update_cost_price' => 'nullable|boolean',
            'supplier_name' => 'nullable|string|max:150',
            'notes' => 'nullable|string|max:500',
        ]);

        $type = $validated['type'] ?? 'delivery';
        $quantity = round((float) $validated['quantity'], 3);

        if ($type === 'delivery' && $quantity <= 0) {
            return response()->json([
                'message' => 'Delivery quantity must be greater than zero.',
            ], 422);
        }

        if (abs($quantity) < 0.001) {
            return response()->json([
                'message' => 'Quantity change cannot be zero.',
            ], 422);
        }

        $deliveryDate = !empty($validated['delivery_date'])
            ? Carbon::parse($validated['delivery_date'])->toDateString()
            : now()->toDateString();

        return DB::transaction(function () use ($validated, $userId, $type, $quantity, $deliveryDate, $request) {
            $product = Product::where('id', $validated['product_id'])
                ->where('user_id', $userId)
                ->lockForUpdate()
                ->firstOrFail();

            $stockBefore = round((float) $product->stock, 3);
            $stockAfter = round($stockBefore + $quantity, 3);

            if ($stockAfter < 0) {
                return response()->json([
                    'message' => 'Stock adjustment would result in negative stock.',
                ], 422);
            }

            $productUpdates = ['stock' => $stockAfter];
            if ($type === 'delivery') {
                $existingDate = $product->last_delivery_date?->toDateString();
                if ($existingDate === null || $deliveryDate >= $existingDate) {
                    $productUpdates['last_delivery_date'] = $deliveryDate;
                }
            }

            if (
                array_key_exists('unit_cost', $validated) &&
                $validated['unit_cost'] !== null &&
                ($validated['update_cost_price'] ?? false)
            ) {
                $productUpdates['cost_price'] = round((float) $validated['unit_cost'], 2);
            }

            $product->update($productUpdates);

            $movement = StockMovement::create([
                'user_id' => $userId,
                'product_id' => $product->id,
                'type' => $type,
                'quantity' => $quantity,
                'stock_before' => $stockBefore,
                'stock_after' => $stockAfter,
                'unit_cost' => array_key_exists('unit_cost', $validated) && $validated['unit_cost'] !== null
                    ? round((float) $validated['unit_cost'], 2)
                    : $product->cost_price,
                'supplier_name' => isset($validated['supplier_name']) && trim($validated['supplier_name']) !== ''
                    ? trim($validated['supplier_name'])
                    : null,
                'delivery_date' => $deliveryDate,
                'notes' => isset($validated['notes']) && trim($validated['notes']) !== ''
                    ? trim($validated['notes'])
                    : null,
            ]);

            AuditLogger::log('stock.movement', $request, [
                'movement_id' => $movement->id,
                'product_id' => $product->id,
                'type' => $type,
                'quantity' => $quantity,
                'stock_before' => $stockBefore,
                'stock_after' => $stockAfter,
                'delivery_date' => $deliveryDate,
            ]);

            $movement->load('product:id,name,unit,category,stock');

            return response()->json([
                'message' => $type === 'delivery'
                    ? 'Stock delivery recorded successfully'
                    : 'Stock adjustment recorded successfully',
                'movement' => $movement,
                'product' => $product->fresh(),
            ], 201);
        });
    }
}
