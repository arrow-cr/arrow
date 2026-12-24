require "./spec_helper"

private alias PK = Arrow::Kernels

describe "Arrow-RS Parity Upgrades" do
  describe "Concrete Array Types & Builders" do
    it "builds, slices, compares, and releases BinaryViewArray & BinaryViewArrayBuilder" do
      with_checked_pool do |pool|
        builder = Arrow::BinaryViewArrayBuilder.new(4, pool: pool)
        builder.append(Bytes.empty)
        builder.append(Bytes[0, 1, 2, 255]) # inline (<= 12)
        builder.append_null
        long_payload = Bytes.new(32) { |i| (i * 7 + 3).to_u8 }
        builder.append(long_payload) # outline (> 12)
        arr = builder.finish

        arr.data_type.should eq(Arrow::DataType.binary_view)
        arr.length.should eq(4)
        arr.null_count.should eq(1)
        arr.views_ptr[1].inline?.should be_true
        arr.views_ptr[3].inline?.should be_false
        arr.data_buffers.size.should eq(1)

        arr[0].should eq(Bytes.empty)
        arr[1].should eq(Bytes[0, 1, 2, 255])
        arr[2].should be_nil
        arr[3].should eq(long_payload)
        arr.equals_bytes?(3, long_payload).should be_true
        arr.equals_bytes?(1, Bytes[0, 1, 2, 254]).should be_false

        sliced = arr.slice(1, 3)
        sliced.to_a.should eq([Bytes[0, 1, 2, 255], nil, long_payload])

        sliced.release
        arr.release
      end
    end

    it "builds, formats, parses, and slices Decimal128Array & Decimal128ArrayBuilder" do
      with_checked_pool do |pool|
        Arrow::Decimal128Array.parse("123.45", 10, 2).should eq(12345_i128)
        Arrow::Decimal128Array.parse("-0.05", 10, 2).should eq(-5_i128)
        Arrow::Decimal128Array.parse("+42", 10, 2).should eq(4200_i128)
        Arrow::Decimal128Array.parse("1200", 10, -2).should eq(12_i128)
        Arrow::Decimal128Array.parse("0", 10, -2).should eq(0_i128)

        expect_raises(Arrow::CastError) { Arrow::Decimal128Array.parse("123.456", 10, 2) }
        expect_raises(Arrow::CastError) { Arrow::Decimal128Array.parse("1000", 3, 0) }
        expect_raises(ArgumentError) { Arrow::Decimal128Array.parse("abc", 10, 2) }

        b = Arrow::Decimal128ArrayBuilder.new(18, 2, pool: pool)
        b.append_parsed("123.45")
        b.append_parsed("-0.05")
        b.append_null
        b.append(0_i128)
        arr = b.finish

        arr.data_type.should eq(Arrow::DataType.decimal128(18, 2))
        arr.precision.should eq(18_u8)
        arr.scale.should eq(2_i8)
        arr.length.should eq(4)
        arr.null_count.should eq(1)
        arr.format_value(0).should eq("123.45")
        arr.format_value(1).should eq("-0.05")
        arr.format_value?(2).should be_nil
        arr.format_value(3).should eq("0.00")

        # Negative scale formatting
        Arrow::Decimal128Array.format_i128(12_i128, -2).should eq("1200")
        Arrow::Decimal128Array.format_i128(-12_i128, -2).should eq("-1200")
        Arrow::Decimal128Array.format_i128(0_i128, -2).should eq("0")

        sliced = arr.slice(1, 2)
        sliced.to_a.should eq([-5_i128, nil])
        sliced.release
        arr.release
      end
    end

    it "builds and slices MapArray, MapArrayBuilder, BooleanArrayBuilder, StructArrayBuilder, NullColumnArray" do
      with_checked_pool do |pool|
        # BooleanArrayBuilder
        bb = Arrow::BooleanArrayBuilder.new(2, pool: pool)
        100.times do |i|
          if i % 5 == 0
            bb.append_null
          else
            bb.append(i.even?)
          end
        end
        bools = bb.finish
        bools.length.should eq(100)
        bools.null_count.should eq(20)
        bools[0].should be_nil
        bools[1].should eq(false)
        bools[2].should eq(true)
        bools.release

        # StructArrayBuilder
        sb = Arrow::StructArrayBuilder.new(["a", "b"], 4, pool: pool)
        sb.append_valid
        sb.append_null
        sb.append_valid
        ca = Arrow::Int32Array.from_values([1_i32, 2_i32, 3_i32], pool: pool)
        cb = Arrow::Utf8ViewArray.from_values(["x", "y", "z"], pool: pool)
        sa = sb.finish([ca, cb] of Arrow::ColumnArray)
        sa.length.should eq(3)
        sa.null_count.should eq(1)
        sa.null?(1).should be_true
        sa.release

        # MapArray & MapArrayBuilder
        mb = Arrow::MapArrayBuilder.new(4, pool: pool)
        mb.append_map(2)
        mb.append_null
        mb.append_map(0)
        mb.append_map(1)
        mk = Arrow::Utf8ViewArray.from_values(["k1", "k2", "k3"], pool: pool)
        mv = Arrow::Int64Array.from_values([10_i64, 20_i64, 30_i64], pool: pool)
        map_arr = mb.finish(mk, mv)
        map_arr.length.should eq(4)
        map_arr.null_count.should eq(1)
        map_arr.data_type.should eq(Arrow::DataType.map(Arrow::DataType.utf8_view, Arrow::DataType.int64))
        map_arr.map_length(0).should eq(2)
        map_arr.map_length(1).should eq(0)
        map_arr.map_length(2).should eq(0)
        map_arr.map_length(3).should eq(1)
        map_arr.map_slice?(1).should be_nil

        s0 = map_arr.map_slice(0)
        s0.child("key").as(Arrow::Utf8ViewArray).to_a.should eq(["k1", "k2"])
        s0.child("value").as(Arrow::Int64Array).to_a.should eq([10_i64, 20_i64])
        s0.release

        sliced_map = map_arr.slice(1, 3)
        sliced_map.null?(0).should be_true
        sliced_map.map_length(2).should eq(1)
        sliced_map.release
        map_arr.release

        # NullColumnArray
        na = Arrow::NullColumnArray.new(5)
        na.length.should eq(5)
        na.null_count.should eq(5)
        na.data_type.should eq(Arrow::DataType.null)
        na.null?(2).should be_true
        na.valid?(2).should be_false
        na[2].should be_nil
        na.to_a.should eq([nil, nil, nil, nil, nil])
        na_sub = na.slice(1, 3)
        na_sub.length.should eq(3)
        na_sub.release
        na.release
      end
    end

    it "builds and slices IntervalArray for YearMonth, DayTime, and MonthDayNano" do
      with_checked_pool do |pool|
        sizeof(Arrow::IntervalDayTime).should eq(8)
        sizeof(Arrow::IntervalMonthDayNano).should eq(16)

        dt_ym = Arrow::DataType.interval(Arrow::IntervalUnit::YearMonth)
        dt_dt = Arrow::DataType.interval(Arrow::IntervalUnit::DayTime)
        dt_mdn = Arrow::DataType.interval(Arrow::IntervalUnit::MonthDayNano)
        dt_ym.interval?.should be_true
        dt_ym.temporal?.should be_true
        dt_ym.primitive_byte_width.should eq(4)
        dt_dt.primitive_byte_width.should eq(8)
        dt_mdn.primitive_byte_width.should eq(16)
        dt_mdn.to_s.should eq("Interval(MonthDayNano)")

        b_ym = Arrow::IntervalArrayBuilder.new(Arrow::IntervalUnit::YearMonth, pool: pool)
        b_ym.append_year_month(14)
        b_ym.append_null
        b_ym.append_year_month(-3)
        arr_ym = b_ym.finish
        arr_ym.year_month_at(0).should eq(14)
        arr_ym.year_month_at(1).should be_nil
        arr_ym[2].should eq(Arrow::IntervalMonthDayNano.new(-3, 0, 0_i64))
        arr_ym.release

        b_dt = Arrow::IntervalArrayBuilder.new(Arrow::IntervalUnit::DayTime, pool: pool)
        b_dt.append_day_time(Arrow::IntervalDayTime.new(2, 500))
        b_dt.append_null
        arr_dt = b_dt.finish
        arr_dt.day_time_at(0).should eq(Arrow::IntervalDayTime.new(2, 500))
        arr_dt[0].should eq(Arrow::IntervalMonthDayNano.new(0, 2, 500_000_000_i64))
        arr_dt.release

        b_mdn = Arrow::IntervalArrayBuilder.new(Arrow::IntervalUnit::MonthDayNano, pool: pool)
        v1 = Arrow::IntervalMonthDayNano.new(1, 10, 123456_i64)
        v2 = Arrow::IntervalMonthDayNano.new(-1, -2, -50_i64)
        b_mdn.append_month_day_nano(v1)
        b_mdn.append_null
        b_mdn.append_month_day_nano(v2)
        arr_mdn = b_mdn.finish
        arr_mdn.to_a.should eq([v1, nil, v2])
        s_mdn = arr_mdn.slice(1, 2)
        s_mdn.to_a.should eq([nil, v2])
        s_mdn.release
        arr_mdn.release
      end
    end
  end

  describe "Compute Kernels" do
    it "supports rem/mod, neg, div_scalar, sub_scalar_left, div_scalar_left, bitwise ops, and checked arithmetic" do
      with_checked_pool do |pool|
        a = Arrow::Int64Array.from_nullable([10_i64, -7_i64, nil, 15_i64], pool: pool)
        b = Arrow::Int64Array.from_nullable([3_i64, 3_i64, 2_i64, 4_i64], pool: pool)

        r = PK.rem(a, b, pool)
        r.to_a.should eq([1_i64, -1_i64, nil, 3_i64])
        r.release

        m = PK.mod(a, b, pool)
        m.to_a.should eq([1_i64, -1_i64, nil, 3_i64])
        m.release

        n = PK.neg(a, pool)
        n.to_a.should eq([-10_i64, 7_i64, nil, -15_i64])
        n.release

        ds = PK.div_scalar(a, 2_i64, pool)
        ds.to_a.should eq([5_i64, -3_i64, nil, 7_i64])
        ds.release

        sl = PK.sub_scalar_left(100_i64, a, pool)
        sl.to_a.should eq([90_i64, 107_i64, nil, 85_i64])
        sl.release

        dl = PK.div_scalar_left(100_i64, b, pool)
        dl.to_a.should eq([33_i64, 33_i64, 50_i64, 25_i64])
        dl.release

        # Bitwise ops
        x = Arrow::Int32Array.from_nullable([0b1100_i32, 0b1010_i32, nil], pool: pool)
        y = Arrow::Int32Array.from_nullable([0b1010_i32, 0b0110_i32, 1_i32], pool: pool)
        sh = Arrow::Int32Array.from_values([2_i32, 1_i32, 1_i32], pool: pool)

        ba = PK.bit_and(x, y, pool)
        ba.to_a.should eq([0b1000_i32, 0b0010_i32, nil])
        ba.release

        bo = PK.bit_or(x, y, pool)
        bo.to_a.should eq([0b1110_i32, 0b1110_i32, nil])
        bo.release

        bx = PK.bit_xor(x, y, pool)
        bx.to_a.should eq([0b0110_i32, 0b1100_i32, nil])
        bx.release

        bsl = PK.shl(x, sh, pool)
        bsl.to_a.should eq([0b110000_i32, 0b10100_i32, nil])
        bsl.release

        bsr = PK.shr(x, sh, pool)
        bsr.to_a.should eq([0b11_i32, 0b101_i32, nil])
        bsr.release

        sh.release
        y.release
        x.release

        # Checked integer arithmetic (overflow raises ArithmeticError with zero leaks)
        c1 = Arrow::Int8Array.from_nullable([100_i8, 120_i8, nil], pool: pool)
        c2 = Arrow::Int8Array.from_nullable([20_i8, 10_i8, 50_i8], pool: pool)
        expect_raises(Arrow::ArithmeticError) { PK.add_checked(c1, c2, pool) }
        expect_raises(Arrow::ArithmeticError) { PK.mul_checked(c1, c2, pool) }

        c3 = Arrow::Int8Array.from_nullable([-120_i8, nil], pool: pool)
        c4 = Arrow::Int8Array.from_nullable([20_i8, 50_i8], pool: pool)
        expect_raises(Arrow::ArithmeticError) { PK.sub_checked(c3, c4, pool) }

        c5 = Arrow::Int8Array.from_nullable([10_i8, nil], pool: pool)
        c6 = Arrow::Int8Array.from_nullable([5_i8, 100_i8], pool: pool)
        ok_add = PK.add_checked(c5, c6, pool)
        ok_add.to_a.should eq([15_i8, nil])
        ok_add.release
        ok_sub = PK.sub_checked(c5, c6, pool)
        ok_sub.to_a.should eq([5_i8, nil])
        ok_sub.release
        ok_mul = PK.mul_checked(c5, c6, pool)
        ok_mul.to_a.should eq([50_i8, nil])
        ok_mul.release

        c6.release
        c5.release
        c4.release
        c3.release
        c2.release
        c1.release
        b.release
        a.release
      end
    end

    it "supports Decimal128 add/sub/mul/div/neg with zero leaks" do
      with_checked_pool do |pool|
        d1 = Arrow::Decimal128Array.from_nullable([1000_i128, nil, -250_i128], 18, 2, pool: pool)
        d2 = Arrow::Decimal128Array.from_nullable([400_i128, 100_i128, 50_i128], 18, 2, pool: pool)

        sum = PK.add(d1, d2, pool)
        sum.to_a.should eq([1400_i128, nil, -200_i128])
        sum.format_value(0).should eq("14.00")
        sum.release

        diff = PK.sub(d1, d2, pool)
        diff.to_a.should eq([600_i128, nil, -300_i128])
        diff.release

        prod = PK.mul(d1, d2, pool)
        prod.scale.should eq(4_i8)
        prod.to_a.should eq([400_000_i128, nil, -12_500_i128])
        prod.format_value(0).should eq("40.0000")
        prod.release

        quot = PK.div(d1, d2, pool)
        quot.scale.should eq(2_i8)
        quot.to_a.should eq([250_i128, nil, -500_i128])
        quot.format_value(0).should eq("2.50")
        quot.format_value(2).should eq("-5.00")
        quot.release

        negd = PK.neg(d1, pool)
        negd.to_a.should eq([-1000_i128, nil, 250_i128])
        negd.release

        # Division by zero raises cleanly without leaking
        dz = Arrow::Decimal128Array.from_values([0_i128, 1_i128, 1_i128], 18, 2, pool: pool)
        expect_raises(Arrow::ArithmeticError) { PK.div(d1, dz, pool) }
        dz.release

        d2.release
        d1.release
      end
    end

    it "compares Boolean, Utf8View, BinaryView, Decimal128, and evaluates IS [NOT] DISTINCT FROM" do
      with_checked_pool do |pool|
        # Boolean vs Boolean
        b1 = Arrow::BooleanArray.from_nullable([false, true, true, nil], pool: pool)
        b2 = Arrow::BooleanArray.from_nullable([true, true, false, true], pool: pool)
        beq = PK.compare(b1, b2, PK::ComparisonOp::Eq, pool)
        beq.to_a.should eq([false, true, false, nil])
        beq.release
        blt = PK.compare(b1, b2, PK::ComparisonOp::Lt, pool)
        blt.to_a.should eq([true, false, false, nil])
        blt.release
        b2.release
        b1.release

        # Utf8View vs Utf8View
        s1 = Arrow::Utf8ViewArray.from_nullable(["apple", "very-long-string-alpha", nil, "zebra"], pool: pool)
        s2 = Arrow::Utf8ViewArray.from_nullable(["apple", "very-long-string-beta", "x", "ant"], pool: pool)
        seq = PK.compare(s1, s2, PK::ComparisonOp::Eq, pool)
        seq.to_a.should eq([true, false, nil, false])
        seq.release
        slt = PK.compare(s1, s2, PK::ComparisonOp::Lt, pool)
        slt.to_a.should eq([false, true, nil, false])
        slt.release
        s2.release
        s1.release

        # BinaryView vs BinaryView & scalar
        bv1 = Arrow::BinaryViewArray.from_nullable([Bytes[1, 2], Bytes[1, 3], nil], pool: pool)
        bv2 = Arrow::BinaryViewArray.from_nullable([Bytes[1, 2], Bytes[1, 2], Bytes[0]], pool: pool)
        bv_eq = PK.compare(bv1, bv2, PK::ComparisonOp::Eq, pool)
        bv_eq.to_a.should eq([true, false, nil])
        bv_eq.release
        bv_gt = PK.compare(bv1, bv2, PK::ComparisonOp::Gt, pool)
        bv_gt.to_a.should eq([false, true, nil])
        bv_gt.release
        bv_sc = PK.compare_binary_scalar(bv1, Bytes[1, 2], PK::ComparisonOp::Eq, pool)
        bv_sc.to_a.should eq([true, false, nil])
        bv_sc.release
        bv2.release
        bv1.release

        # Decimal128 vs Decimal128 (different scales: 1.50 == 1.500)
        dc1 = Arrow::Decimal128Array.from_nullable([150_i128, -200_i128, nil], 10, 2, pool: pool)
        dc2 = Arrow::Decimal128Array.from_nullable([1500_i128, -1000_i128, 0_i128], 10, 3, pool: pool)
        dc_eq = PK.compare(dc1, dc2, PK::ComparisonOp::Eq, pool)
        dc_eq.to_a.should eq([true, false, nil])
        dc_eq.release
        dc_lt = PK.compare(dc1, dc2, PK::ComparisonOp::Lt, pool)
        dc_lt.to_a.should eq([false, true, nil])
        dc_lt.release
        dc2.release
        dc1.release

        # IS DISTINCT FROM / IS NOT DISTINCT FROM (always non-null, NaN == NaN, NULL == NULL)
        f1 = Arrow::Float64Array.from_nullable([1.0, nil, nil, Float64::NAN, -0.0], pool: pool)
        f2 = Arrow::Float64Array.from_nullable([1.0, nil, 2.0, Float64::NAN, 0.0], pool: pool)
        ndf = PK.is_not_distinct_from(f1, f2, pool)
        ndf.null_count.should eq(0)
        ndf.to_a.should eq([true, true, false, true, true])
        ndf.release

        df = PK.is_distinct_from(f1, f2, pool)
        df.null_count.should eq(0)
        df.to_a.should eq([false, false, true, false, false])
        df.release

        f2.release
        f1.release
      end
    end

    it "supports take, take_nullable, concat_arrays, and zip across all extended array types" do
      with_checked_pool do |pool|
        sel = Arrow::SelectionVector.from_indices([2_u32, 0_u32], pool: pool)
        null_idx = [1, -1, 0]

        # DictionaryArray
        raw_u = Arrow::Utf8ViewArray.from_nullable(["a", nil, "long-dict-entry-value"], pool: pool)
        dict = Arrow::DictionaryArray.encode(raw_u, pool: pool)
        raw_u.release

        t_dict = PK.take(dict, sel, pool).as(Arrow::DictionaryArray)
        t_dict.value_string_at(0).should eq("long-dict-entry-value")
        t_dict.value_string_at(1).should eq("a")

        tn_dict = PK.take_nullable(dict, null_idx, pool).as(Arrow::DictionaryArray)
        tn_dict.value_string_at?(0).should be_nil
        tn_dict.value_string_at?(1).should be_nil
        tn_dict.value_string_at(2).should eq("a")

        c_dict = PK.concat_arrays([t_dict, tn_dict] of Arrow::ColumnArray, pool).as(Arrow::DictionaryArray)
        c_dict.length.should eq(5)
        c_dict.value_string_at(0).should eq("long-dict-entry-value")
        c_dict.value_string_at(1).should eq("a")
        c_dict.value_string_at?(2).should be_nil
        c_dict.value_string_at?(3).should be_nil
        c_dict.value_string_at(4).should eq("a")
        c_dict.release
        tn_dict.release
        t_dict.release
        dict.release

        # ConstantArray take_nullable & concat
        ca = Arrow::ConstantArray.new(Arrow::Int64Array.from_values([42_i64], pool: pool), 3)
        tn_ca = PK.take_nullable(ca, [0, -1, 2], pool).as(Arrow::Int64Array)
        tn_ca.to_a.should eq([42_i64, nil, 42_i64])
        c_ca = PK.concat_arrays([ca, tn_ca] of Arrow::ColumnArray, pool).as(Arrow::Int64Array)
        c_ca.to_a.should eq([42_i64, 42_i64, 42_i64, 42_i64, nil, 42_i64])
        c_ca.release
        tn_ca.release
        ca.release

        # BinaryViewArray, Decimal128Array, IntervalArray, NullColumnArray, MapArray
        bv = Arrow::BinaryViewArray.from_nullable([Bytes[1], nil, Bytes[2, 3]], pool: pool)
        t_bv = PK.take(bv, sel, pool).as(Arrow::BinaryViewArray)
        tn_bv = PK.take_nullable(bv, null_idx, pool).as(Arrow::BinaryViewArray)
        c_bv = PK.concat_arrays([t_bv, tn_bv] of Arrow::ColumnArray, pool).as(Arrow::BinaryViewArray)
        c_bv.to_a.should eq([Bytes[2, 3], Bytes[1], nil, nil, Bytes[1]])
        c_bv.release
        tn_bv.release
        t_bv.release
        bv.release

        dec = Arrow::Decimal128Array.from_nullable([10_i128, nil, 30_i128], 10, 2, pool: pool)
        t_dec = PK.take(dec, sel, pool).as(Arrow::Decimal128Array)
        tn_dec = PK.take_nullable(dec, null_idx, pool).as(Arrow::Decimal128Array)
        c_dec = PK.concat_arrays([t_dec, tn_dec] of Arrow::ColumnArray, pool).as(Arrow::Decimal128Array)
        c_dec.to_a.should eq([30_i128, 10_i128, nil, nil, 10_i128])
        c_dec.release
        tn_dec.release
        t_dec.release
        dec.release

        iv1 = Arrow::IntervalMonthDayNano.new(1, 0, 0_i64)
        iv3 = Arrow::IntervalMonthDayNano.new(3, 2, 1_i64)
        iv = Arrow::IntervalArray.from_month_day_nano([iv1, nil, iv3], pool: pool)
        t_iv = PK.take(iv, sel, pool).as(Arrow::IntervalArray)
        tn_iv = PK.take_nullable(iv, null_idx, pool).as(Arrow::IntervalArray)
        c_iv = PK.concat_arrays([t_iv, tn_iv] of Arrow::ColumnArray, pool).as(Arrow::IntervalArray)
        c_iv.to_a.should eq([iv3, iv1, nil, nil, iv1])
        c_iv.release
        tn_iv.release
        t_iv.release
        iv.release

        na = Arrow::NullColumnArray.new(3)
        t_na = PK.take(na, sel, pool).as(Arrow::NullColumnArray)
        tn_na = PK.take_nullable(na, null_idx, pool).as(Arrow::NullColumnArray)
        c_na = PK.concat_arrays([t_na, tn_na] of Arrow::ColumnArray, pool).as(Arrow::NullColumnArray)
        c_na.length.should eq(5)
        c_na.release
        tn_na.release
        t_na.release
        na.release

        mb = Arrow::MapArrayBuilder.new(3, pool: pool)
        mb.append_map(1)
        mb.append_null
        mb.append_map(2)
        map_arr = mb.finish(
          Arrow::Utf8ViewArray.from_values(["a", "b", "c"], pool: pool),
          Arrow::Int64Array.from_values([1_i64, 2_i64, 3_i64], pool: pool)
        )
        t_map = PK.take(map_arr, sel, pool).as(Arrow::MapArray)
        tn_map = PK.take_nullable(map_arr, null_idx, pool).as(Arrow::MapArray)
        c_map = PK.concat_arrays([t_map, tn_map] of Arrow::ColumnArray, pool).as(Arrow::MapArray)
        c_map.length.should eq(5)
        c_map.map_length(0).should eq(2)
        c_map.map_length(1).should eq(1)
        c_map.null?(2).should be_true
        c_map.null?(3).should be_true
        c_map.map_length(4).should eq(1)
        c_map.release
        tn_map.release
        t_map.release
        map_arr.release

        # zip / if_then_else
        mask = Arrow::BooleanArray.from_nullable([true, false, nil, true], pool: pool)
        t_i = Arrow::Int64Array.from_nullable([10_i64, 20_i64, 30_i64, nil], pool: pool)
        f_i = Arrow::Int64Array.from_nullable([100_i64, 200_i64, 300_i64, 400_i64], pool: pool)
        z_i = PK.zip(mask, t_i, f_i, pool).as(Arrow::Int64Array)
        z_i.to_a.should eq([10_i64, 200_i64, 300_i64, nil])
        z_i.release

        # zip with ConstantArray + Utf8ViewArray
        t_s = Arrow::ConstantArray.new(Arrow::Utf8ViewArray.from_values(["yes-long-constant-string"], pool: pool), 4)
        f_s = Arrow::Utf8ViewArray.from_nullable(["n0", "n1-very-long-string-falsy", nil, "n3"], pool: pool)
        z_s = PK.if_then_else(mask, t_s, f_s, pool).as(Arrow::Utf8ViewArray)
        z_s.to_a.should eq(["yes-long-constant-string", "n1-very-long-string-falsy", nil, "yes-long-constant-string"])
        z_s.release
        f_s.release
        t_s.release
        f_i.release
        t_i.release
        mask.release
        sel.release
      end
    end
  end

  describe "RowEncoder Extensions & Sortable Memcmp Keys" do
    it "encodes and decodes Decimal128, BinaryView, Interval, ConstantArray, and NullColumnArray" do
      with_checked_pool do |pool|
        dec = Arrow::Decimal128Array.from_nullable([12345_i128, nil, -99_i128], 18, 2, pool: pool)
        bin = Arrow::BinaryViewArray.from_nullable([Bytes[0, 1], nil, Bytes[9, 8, 7, 6, 5, 4, 3, 2, 1, 0, 11, 12, 13, 14]], pool: pool)
        iv = Arrow::IntervalArray.from_month_day_nano([
          Arrow::IntervalMonthDayNano.new(1, 2, 3_i64),
          nil,
          Arrow::IntervalMonthDayNano.new(-1, -2, -3_i64),
        ], pool: pool)
        ca = Arrow::ConstantArray.new(Arrow::Int64Array.from_values([77_i64], pool: pool), 3)
        na = Arrow::NullColumnArray.new(3)

        cols = [dec, bin, iv, ca, na] of Arrow::ColumnArray
        enc = Arrow::RowEncoder.encode(cols, 3, pool)
        decoded = Arrow::RowEncoder.decode(enc.data.data_ptr, enc.offsets_ptr, 3, cols.map(&.data_type), pool)

        decoded[0].as(Arrow::Decimal128Array).to_a.should eq([12345_i128, nil, -99_i128])
        decoded[1].as(Arrow::BinaryViewArray).to_a.should eq([Bytes[0, 1], nil, Bytes[9, 8, 7, 6, 5, 4, 3, 2, 1, 0, 11, 12, 13, 14]])
        decoded[2].as(Arrow::IntervalArray).to_a.should eq([
          Arrow::IntervalMonthDayNano.new(1, 2, 3_i64),
          nil,
          Arrow::IntervalMonthDayNano.new(-1, -2, -3_i64),
        ])
        decoded[3].as(Arrow::Int64Array).to_a.should eq([77_i64, 77_i64, 77_i64])
        decoded[4].as(Arrow::NullColumnArray).length.should eq(3)

        decoded.each(&.release)
        enc.release
        cols.each(&.release)
      end
    end

    it "produces strictly order-preserving memcmp keys via encode_sortable for all primitive, string, binary, decimal, and multi-column sorts" do
      with_checked_pool do |pool|
        # Signed Int64 including extremes and NULL
        i64 = Arrow::Int64Array.from_nullable([10_i64, Int64::MIN, -1_i64, 0_i64, Int64::MAX, nil], pool: pool)
        enc_i = Arrow::RowEncoder.encode_sortable([i64] of Arrow::ColumnArray, 6, pool: pool)
        order_i = (0...6).to_a.sort { |a, b| Arrow::RowEncoder.compare_sortable_bytes(enc_i.row_bytes(a), enc_i.row_bytes(b)) }
        order_i.map { |r| i64[r] }.should eq([Int64::MIN, -1_i64, 0_i64, 10_i64, Int64::MAX, nil])
        enc_i.release

        # Descending with nulls_first = true
        enc_id = Arrow::RowEncoder.encode_sortable([i64] of Arrow::ColumnArray, 6, descending: [true], nulls_first: [true], pool: pool)
        order_id = (0...6).to_a.sort { |a, b| Arrow::RowEncoder.compare_sortable_bytes(enc_id.row_bytes(a), enc_id.row_bytes(b)) }
        order_id.map { |r| i64[r] }.should eq([nil, Int64::MAX, 10_i64, 0_i64, -1_i64, Int64::MIN])
        enc_id.release
        i64.release

        # Float64 total order: -Inf < -2.5 < -0.0 == +0.0 < 1.5 < +Inf < NaN < NULL
        f64 = Arrow::Float64Array.from_nullable([Float64::NAN, 1.5, -Float64::INFINITY, -2.5, 0.0, Float64::INFINITY, nil], pool: pool)
        enc_f = Arrow::RowEncoder.encode_sortable([f64] of Arrow::ColumnArray, 7, pool: pool)
        order_f = (0...7).to_a.sort { |a, b| Arrow::RowEncoder.compare_sortable_bytes(enc_f.row_bytes(a), enc_f.row_bytes(b)) }
        sorted_f = order_f.map { |r| f64[r] }
        sorted_f[0].should eq(-Float64::INFINITY)
        sorted_f[1].should eq(-2.5)
        sorted_f[2].should eq(0.0)
        sorted_f[3].should eq(1.5)
        sorted_f[4].should eq(Float64::INFINITY)
        sorted_f[5].not_nil!.nan?.should be_true
        sorted_f[6].should be_nil
        enc_f.release
        f64.release

        # BinaryView with embedded 0x00 bytes + multi-column tie-breaker!
        bv = Arrow::BinaryViewArray.from_values([
          Bytes[0, 1],
          Bytes[0],
          Bytes.empty,
          Bytes[0, 0],
          Bytes[0],
          Bytes[1],
        ], pool: pool)
        tie = Arrow::Int32Array.from_values([1_i32, 20_i32, 1_i32, 1_i32, 10_i32, 1_i32], pool: pool)
        enc_b = Arrow::RowEncoder.encode_sortable([bv, tie] of Arrow::ColumnArray, 6, pool: pool)
        order_b = (0...6).to_a.sort { |a, b| Arrow::RowEncoder.compare_sortable_bytes(enc_b.row_bytes(a), enc_b.row_bytes(b)) }
        order_b.map { |r| {bv[r], tie[r]} }.should eq([
          {Bytes.empty, 1_i32},
          {Bytes[0], 10_i32},
          {Bytes[0], 20_i32},
          {Bytes[0, 0], 1_i32},
          {Bytes[0, 1], 1_i32},
          {Bytes[1], 1_i32},
        ])
        enc_b.release
        tie.release
        bv.release

        # Decimal128 sortable order across huge negative and positive 128-bit values
        big_pos = 10_i128 ** 30
        big_neg = -(10_i128 ** 30)
        dec = Arrow::Decimal128Array.from_nullable([big_pos, 0_i128, big_neg, -1_i128, 1_i128, nil], 38, 2, pool: pool)
        enc_d = Arrow::RowEncoder.encode_sortable([dec] of Arrow::ColumnArray, 6, pool: pool)
        order_d = (0...6).to_a.sort { |a, b| Arrow::RowEncoder.compare_sortable_bytes(enc_d.row_bytes(a), enc_d.row_bytes(b)) }
        order_d.map { |r| dec[r] }.should eq([big_neg, -1_i128, 0_i128, 1_i128, big_pos, nil])
        enc_d.release
        dec.release
      end
    end
  end
  describe "Umbrella Cross-Shard Integration" do
    it "chains compare, filter_batch, selection-aware sum, cast, and CDataInterface roundtrip" do
      Arrow::VERSION.should eq("1.0.0")
      with_checked_pool do |pool|
        schema = Arrow::Schema.new([
          Arrow::Field.new("x", Arrow::DataType.int64, nullable: false),
          Arrow::Field.new("tag", Arrow::DataType.utf8_view, nullable: false),
        ])

        xs = Arrow::Int64Array.from_values((0_i64...100_i64).to_a, pool: pool)
        tags = Arrow::Utf8ViewArray.from_values((0...100).map { |i| i.even? ? "even" : "odd-long-payload-string-#{i}" }, pool: pool)
        batch = Arrow::RecordBatch.new(schema, [xs, tags] of Arrow::ColumnArray)

        mask50 = PK.compare_scalar(xs, 50_i64, PK::ComparisonOp::Gte, pool)
        lazy_filtered = PK.filter_batch(batch, mask50, pool, compact_threshold: 0.25)
        lazy_filtered.filtered?.should be_true
        lazy_filtered.row_count.should eq(50)
        PK.sum(lazy_filtered["x"].as(Arrow::Int64Array), lazy_filtered.selection).should eq((50_i64...100_i64).sum)

        c_schema, c_array = Arrow::CDataInterface.export_batch(lazy_filtered, pool)
        imported = Arrow::CDataInterface.import_batch(pointerof(c_schema), pointerof(c_array), pool)
        imported.row_count.should eq(50)
        as_f64 = PK.cast_numeric(imported["x"].as(Arrow::Int64Array), Float64, pool: pool)
        as_f64[0].should eq(50.0)
        as_f64[49].should eq(99.0)

        as_f64.release
        imported.release
        Arrow::CDataInterface.release_array(pointerof(c_array))
        Arrow::CDataInterface.release_schema(pointerof(c_schema))
        Arrow::CDataInterface.live_export_pins.should eq(0)
        lazy_filtered.release
        mask50.release
        batch.release
      end
    end
  end
end
