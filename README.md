# arrow

Umbrella Apache Arrow shard for Crystal re-exporting core off-GC buffers, logical schemas, columnar arrays, vectorized compute kernels, row encoding, and the Arrow C Data & Stream FFI interfaces.

## Included Shards

Requiring `arrow` pulls in and re-exports the 9 foundational core Arrow shards:

| Shard | Responsibility |
| --- | --- |
| [`arrow-buffer`](https://github.com/arrow-cr/arrow-buffer) | 64-byte aligned off-GC `AlignedBuffer`, slab-cached `MemoryPool`, `ValidityBitmap`, `BytesUtil`, `CancellationToken`, and `Arrow::Error` hierarchy |
| [`arrow-schema`](https://github.com/arrow-cr/arrow-schema) | Compact 16-byte `DataType`, `Field`, `Schema`, `TimeUnit`, `IntervalUnit`, and `TypeKind` |
| [`arrow-array`](https://github.com/arrow-cr/arrow-array) | Flat & nested `ColumnArray`s (`PrimitiveArray`, `BooleanArray`, `Utf8ViewArray`, `BinaryViewArray`, `Decimal128Array`, `IntervalArray`, `ListArray`, `StructArray`, `MapArray`, `DictionaryArray`), builders, `RecordBatch`, `SelectionVector`, `BatchStream`, and `DictionaryEncoder` |
| [`arrow-select`](https://github.com/arrow-cr/arrow-select) | `take`, `take_nullable`, `filter`, `filter_batch`, `zip`/`if_then_else`, `interleave`, `compact`, `concat_arrays`, and `concat_batches` |
| [`arrow-arith`](https://github.com/arrow-cr/arrow-arith) | Vectorized primitive, `Decimal128`, date, timestamp & duration arithmetic, bitwise integer kernels, SQL Kleene boolean logic, and `sum`/`min`/`max` reductions |
| [`arrow-ord`](https://github.com/arrow-cr/arrow-ord) | Vectorized `compare`, `compare_scalar`, `is_distinct_from`, `is_not_distinct_from`, and `eq`/`neq`/`lt`/`lte`/`gt`/`gte` |
| [`arrow-cast`](https://github.com/arrow-cr/arrow-cast) | Strict and non-strict casts between all types (`cast`), vectorized for numbers (`cast_numeric`) |
| [`arrow-row`](https://github.com/arrow-cr/arrow-row) | Canonical hash-key & order-preserving memcmp-sortable multi-column row encoding (`RowEncoder`, `EncodedRows`) |
| [`arrow-ffi`](https://github.com/arrow-cr/arrow-ffi) | Zero-copy Arrow C Data Interface & C Stream Interface FFI (`ArrowCABI`, `CDataInterface`) |

**When to depend on `arrow` vs individual shards:**
- Depend on **`arrow`** in applications, query engines, or notebooks that want the full in-memory Arrow stack with a single dependency.
- Depend on **individual shards** (e.g. `arrow-buffer`, `arrow-schema`, `arrow-array`, `arrow-predicate`, `arrow-stats`, `arrow-file`) in libraries and file-format codecs to keep compile times and dependency graphs minimal.

## Features

- **Zero-GC Columnar Memory:** All array payloads live in 64-byte aligned off-GC `AlignedBuffer`s tracked by a thread-safe `MemoryPool` with slab recycling.
- **Full Arrow Type System & Nested Layouts:** Primitives, `Boolean`, German-style `Utf8View`/`BinaryView`, `Decimal128`, `Date32`, `Timestamp`, `Duration`, `Interval`, `List`, `Struct`, `Map`, and `Dictionary`.
- **Late-Materialization Execution:** Zero-copy `RecordBatch#project`, `RecordBatch#slice`, and `SelectionVector` attachment before materializing via `Kernels.take` / `Kernels.compact`.
- **SIMD-Friendly Compute Kernels:** Auto-vectorized arithmetic, comparisons, Kleene booleans, casts, gathers, concatenations, and aggregates.
- **Zero-Copy Cross-Language Interop:** Export and import `ArrowSchema`, `ArrowArray`, and `ArrowArrayStream` directly via the Arrow C Data & Stream Interfaces.

## Installation

Add this to your application's `shard.yml`:

```yaml
dependencies:
  arrow:
    github: arrow-cr/arrow
    version: ~> 1.0.0
```

## Quick Example

```crystal
require "arrow"

pool = Arrow::MemoryPool.new
schema = Arrow::Schema.new([
  Arrow::Field.new("id", Arrow::DataType.int64, nullable: false),
  Arrow::Field.new("amount", Arrow::DataType.float64, nullable: false),
])

ids = Arrow::Int64Array.from_values([1_i64, 2_i64, 3_i64, 4_i64], pool: pool)
amounts = Arrow::Float64Array.from_values([12.5, 45.0, 8.0, 99.5], pool: pool)
batch = Arrow::RecordBatch.new(schema, [ids, amounts] of Arrow::ColumnArray)

# Filter rows where amount >= 20.0 using vectorized comparison + SelectionVector
mask = Arrow::Kernels.compare_scalar(amounts, 20.0, Arrow::Kernels::ComparisonOp::Gte, pool: pool)
sel = Arrow::SelectionVector.from_boolean_array(mask, pool: pool)
filtered = batch.with_selection(sel, pool: pool)

total = Arrow::Kernels.sum(filtered["amount"].as(Arrow::Float64Array), filtered.selection)
puts "Matched #{filtered.row_count} rows, sum=#{total}"

filtered.release
sel.release
mask.release
batch.release
pool.trim_cache
```

## Testing

```bash
crystal tool format --check src spec
crystal spec
crystal spec -Dexecution_context
crystal spec --release -Darrow_gc_stress # finds buffers used after they were garbage-collected
```

## License

MIT
