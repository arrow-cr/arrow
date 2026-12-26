require "arrow-buffer"
require "arrow-schema"
require "arrow-array"
require "arrow-select"
require "arrow-arith"
require "arrow-ord"
require "arrow-cast"
require "arrow-row"
require "arrow-ffi"

# Umbrella namespace for the Apache Arrow Crystal ecosystem.
#
# Requiring `"arrow"` loads and re-exports the core off-GC buffer pool
# (`arrow-buffer`), logical schema types (`arrow-schema`), columnar arrays and
# `RecordBatch`es (`arrow-array`), compute kernels (`arrow-select`,
# `arrow-arith`, `arrow-ord`, `arrow-cast`), multi-column row encoding
# (`arrow-row`), and the C Data & Stream Interfaces (`arrow-ffi`).
#
# ```
# require "arrow"
#
# pool = Arrow::MemoryPool.new
# values = Arrow::Int64Array.from_values([10_i64, 25_i64, 40_i64], pool: pool)
# mask = Arrow::Kernels.compare_scalar(values, 20_i64, Arrow::Kernels::ComparisonOp::Gt, pool: pool)
# filtered = Arrow::Kernels.filter(values, mask, pool: pool).as(Arrow::Int64Array)
# Arrow::Kernels.sum(filtered) # => 65_i64
#
# filtered.release
# mask.release
# values.release
# pool.trim_cache
# ```
module Arrow
  # Semantic version of the `arrow` umbrella shard.
  VERSION = "1.0.2"
end
