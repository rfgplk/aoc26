; Day 1: Dusty Shed, LLVM IR for x86-64 Linux.
; Build: clang -O3 -Wno-override-module dusty_shed.ll -o dusty_shed_ir
; Run:   ./dusty_shed_ir < input.txt

target triple = "x86_64-unknown-linux-gnu"

%Sparse = type { ptr, i64, i64 }   ; array, length, capacity in IDs
%Token = type { i64, i1 }
%Rank = type { i64, i64 }

@input = internal global [65536 x i8] zeroinitializer, align 64
@histogram = internal global [1024 x i64] zeroinitializer, align 64
@most = internal global [3 x %Rank] zeroinitializer, align 16
@least = internal global [3 x %Rank] zeroinitializer, align 16

@invalid_msg = private constant [44 x i8] c"error: expected unsigned 64-bit decimal IDs\0A"
@few_msg = private constant [40 x i8] c"error: need at least three distinct IDs\0A"
@memory_msg = private constant [35 x i8] c"error: cannot allocate input array\0A"
@io_msg = private constant [28 x i8] c"error: input/output failure\0A"

declare i64 @read(i32, ptr, i64)
declare i64 @write(i32, ptr, i64)
declare ptr @__errno_location()
declare ptr @realloc(ptr, i64)
declare void @free(ptr)
declare void @qsort(ptr, i64, i64, ptr)

define i32 @main() {
entry:
  %sparse = alloca %Sparse, align 8
  %token = alloca %Token, align 8
  %output = alloca [128 x i8], align 16
  store %Sparse zeroinitializer, ptr %sparse, align 8
  store %Token zeroinitializer, ptr %token, align 8
  br label %read

read:
  %length = call i64 @read(i32 0, ptr @input, i64 65536)
  switch i64 %length, label %parse [
    i64 -1, label %read.error
    i64 0, label %eof
  ]

read.error:
  %interrupted = call i1 @is_interrupted()
  br i1 %interrupted, label %read, label %io.error

parse:
  %status = call i32 @parse_chunk(i64 %length, ptr %sparse, ptr %token)
  switch i32 %status, label %invalid [
    i32 0, label %read
    i32 2, label %memory.error
  ]

eof:
  %pending.ptr = getelementptr inbounds %Token, ptr %token, i32 0, i32 1
  %pending = load i1, ptr %pending.ptr, align 8
  br i1 %pending, label %eof.commit, label %rank

eof.commit:
  %id = load i64, ptr %token, align 8
  %committed = call i1 @append_id(ptr %sparse, i64 %id)
  br i1 %committed, label %rank, label %memory.error

rank:
  call void @rank_dense()
  call void @rank_sparse(ptr %sparse)
  %third.ptr = getelementptr inbounds %Rank, ptr @most, i64 2
  %third = load i64, ptr %third.ptr, align 16
  %enough = icmp ne i64 %third, 0
  br i1 %enough, label %stdout, label %too.few

stdout:
  %output.end = getelementptr inbounds i8, ptr %output, i64 128
  %least.start = call ptr @format_product(ptr @least, ptr %output.end)
  %start = call ptr @format_product(ptr @most, ptr %least.start)
  %end.address = ptrtoint ptr %output.end to i64
  %start.address = ptrtoint ptr %start to i64
  %bytes = sub i64 %end.address, %start.address
  %written = call i1 @write_all(i32 1, ptr %start, i64 %bytes)
  br i1 %written, label %cleanup, label %io.error

invalid:
  br label %error

too.few:
  br label %error

memory.error:
  br label %error

io.error:
  br label %error

error:
  %message = phi ptr [ @invalid_msg, %invalid ], [ @few_msg, %too.few ], [ @memory_msg, %memory.error ], [ @io_msg, %io.error ]
  %size = phi i64 [ 44, %invalid ], [ 40, %too.few ], [ 35, %memory.error ], [ 28, %io.error ]
  call i1 @write_all(i32 2, ptr %message, i64 %size)
  br label %cleanup

cleanup:
  %exit = phi i32 [ 0, %stdout ], [ 1, %error ]
  %array = load ptr, ptr %sparse, align 8
  call void @free(ptr %array)
  ret i32 %exit
}

; parses the fixed width prefix in batches of eight 'ddd\n' records
define internal i64 @count_fixed(i64 %length) {
entry:
  br label %loop

loop:
  %offset = phi i64 [ 0, %entry ], [ %next, %count ]
  %remaining = sub i64 %length, %offset
  %full = icmp uge i64 %remaining, 32
  br i1 %full, label %check, label %done

check:
  %address = getelementptr inbounds i8, ptr @input, i64 %offset
  %bytes = load <32 x i8>, ptr %address, align 1
  %digits = sub <32 x i8> %bytes, <i8 48, i8 48, i8 48, i8 10, i8 48, i8 48, i8 48, i8 10, i8 48, i8 48, i8 48, i8 10, i8 48, i8 48, i8 48, i8 10, i8 48, i8 48, i8 48, i8 10, i8 48, i8 48, i8 48, i8 10, i8 48, i8 48, i8 48, i8 10, i8 48, i8 48, i8 48, i8 10>
  %in.range = icmp ule <32 x i8> %digits, <i8 9, i8 9, i8 9, i8 0, i8 9, i8 9, i8 9, i8 0, i8 9, i8 9, i8 9, i8 0, i8 9, i8 9, i8 9, i8 0, i8 9, i8 9, i8 9, i8 0, i8 9, i8 9, i8 9, i8 0, i8 9, i8 9, i8 9, i8 0, i8 9, i8 9, i8 9, i8 0>
  %mask = bitcast <32 x i1> %in.range to i32
  %valid = icmp eq i32 %mask, -1
  br i1 %valid, label %count, label %done

count:
  %words = bitcast <32 x i8> %digits to <8 x i32>
  %hundreds = and <8 x i32> %words, <i32 255, i32 255, i32 255, i32 255, i32 255, i32 255, i32 255, i32 255>
  %shifted.tens = lshr <8 x i32> %words, <i32 8, i32 8, i32 8, i32 8, i32 8, i32 8, i32 8, i32 8>
  %tens = and <8 x i32> %shifted.tens, <i32 255, i32 255, i32 255, i32 255, i32 255, i32 255, i32 255, i32 255>
  %units = lshr <8 x i32> %words, <i32 16, i32 16, i32 16, i32 16, i32 16, i32 16, i32 16, i32 16>
  %hundreds.scaled = mul <8 x i32> %hundreds, <i32 100, i32 100, i32 100, i32 100, i32 100, i32 100, i32 100, i32 100>
  %tens.scaled = mul <8 x i32> %tens, <i32 10, i32 10, i32 10, i32 10, i32 10, i32 10, i32 10, i32 10>
  %prefix = add <8 x i32> %hundreds.scaled, %tens.scaled
  %ids = add <8 x i32> %prefix, %units
  call void @count_lane(<8 x i32> %ids, i32 0)
  call void @count_lane(<8 x i32> %ids, i32 1)
  call void @count_lane(<8 x i32> %ids, i32 2)
  call void @count_lane(<8 x i32> %ids, i32 3)
  call void @count_lane(<8 x i32> %ids, i32 4)
  call void @count_lane(<8 x i32> %ids, i32 5)
  call void @count_lane(<8 x i32> %ids, i32 6)
  call void @count_lane(<8 x i32> %ids, i32 7)
  %next = add i64 %offset, 32
  br label %loop

done:
  ret i64 %offset
}

define internal void @count_lane(<8 x i32> %ids, i32 %lane) alwaysinline {
entry:
  %id32 = extractelement <8 x i32> %ids, i32 %lane
  %id = zext i32 %id32 to i64
  call void @count_id(i64 %id)
  ret void
}

define internal void @count_id(i64 %id) alwaysinline {
entry:
  %address = getelementptr inbounds i64, ptr @histogram, i64 %id
  %count = load i64, ptr %address, align 8
  %incremented = add i64 %count, 1
  store i64 %incremented, ptr %address, align 8
  ret void
}

define internal i32 @parse_chunk(i64 %length, ptr %sparse, ptr %token) {
entry:
  %pending.ptr = getelementptr inbounds %Token, ptr %token, i32 0, i32 1
  %pending = load i1, ptr %pending.ptr, align 8
  %previous = load i64, ptr %token, align 8
  br i1 %pending, label %scalar, label %fixed

fixed:
  %consumed = call i64 @count_fixed(i64 %length)
  br label %scalar

scalar:
  %offset = phi i64 [ 0, %entry ], [ %consumed, %fixed ], [ %next, %digit ], [ %next, %whitespace ], [ %next, %commit ]
  %id = phi i64 [ %previous, %entry ], [ 0, %fixed ], [ %extended, %digit ], [ 0, %whitespace ], [ 0, %commit ]
  %active = phi i1 [ true, %entry ], [ false, %fixed ], [ true, %digit ], [ false, %whitespace ], [ false, %commit ]
  %done = icmp eq i64 %offset, %length
  br i1 %done, label %save, label %character

character:
  %address = getelementptr inbounds i8, ptr @input, i64 %offset
  %byte = load i8, ptr %address, align 1
  %next = add i64 %offset, 1
  %decoded = sub i8 %byte, 48
  %decimal = icmp ule i8 %decoded, 9
  br i1 %decimal, label %overflow.check, label %separator

overflow.check:
  %over.base = icmp ugt i64 %id, 1844674407370955161
  %at.base = icmp eq i64 %id, 1844674407370955161
  %over.last = icmp ugt i8 %decoded, 5
  %over.at.base = and i1 %at.base, %over.last
  %overflow = or i1 %over.base, %over.at.base
  br i1 %overflow, label %invalid, label %digit

digit:
  %value = zext i8 %decoded to i64
  %times.ten = mul nuw i64 %id, 10
  %extended = add nuw i64 %times.ten, %value
  br label %scalar

separator:
  %space = icmp eq i8 %byte, 32
  %control.offset = sub i8 %byte, 9
  %control = icmp ule i8 %control.offset, 4
  %allowed = or i1 %space, %control
  br i1 %allowed, label %whitespace, label %invalid

whitespace:
  br i1 %active, label %commit, label %scalar

commit:
  %committed = call i1 @append_id(ptr %sparse, i64 %id)
  br i1 %committed, label %scalar, label %memory.error

save:
  store i64 %id, ptr %token, align 8
  store i1 %active, ptr %pending.ptr, align 8
  ret i32 0

invalid:
  ret i32 1

memory.error:
  ret i32 2
}

define internal i1 @append_id(ptr %sparse, i64 %id) {
entry:
  %small = icmp ult i64 %id, 1024
  br i1 %small, label %dense, label %large

dense:
  call void @count_id(i64 %id)
  ret i1 true

large:
  %length.ptr = getelementptr inbounds %Sparse, ptr %sparse, i32 0, i32 1
  %capacity.ptr = getelementptr inbounds %Sparse, ptr %sparse, i32 0, i32 2
  %array = load ptr, ptr %sparse, align 8
  %length = load i64, ptr %length.ptr, align 8
  %capacity = load i64, ptr %capacity.ptr, align 8
  %full = icmp eq i64 %length, %capacity
  br i1 %full, label %grow, label %store

grow:
  ; keeps doubled byte size below 2^63
  %too.large = icmp uge i64 %capacity, 576460752303423488
  br i1 %too.large, label %failure, label %allocate

allocate:
  %first = icmp eq i64 %capacity, 0
  %doubled = shl nuw i64 %capacity, 1
  %new.capacity = select i1 %first, i64 512, i64 %doubled
  %bytes = shl nuw i64 %new.capacity, 3
  %new.array = call ptr @realloc(ptr %array, i64 %bytes)
  %allocated = icmp ne ptr %new.array, null
  br i1 %allocated, label %save.array, label %failure

save.array:
  store ptr %new.array, ptr %sparse, align 8
  store i64 %new.capacity, ptr %capacity.ptr, align 8
  br label %store

store:
  %current.array = phi ptr [ %array, %large ], [ %new.array, %save.array ]
  %address = getelementptr inbounds i64, ptr %current.array, i64 %length
  %next = add nuw i64 %length, 1
  store i64 %id, ptr %address, align 8
  store i64 %next, ptr %length.ptr, align 8
  ret i1 true

failure:
  ret i1 false
}

define internal void @rank_dense() {
entry:
  br label %loop

loop:
  %id = phi i64 [ 0, %entry ], [ %next, %advance ]
  %address = getelementptr inbounds i64, ptr @histogram, i64 %id
  %count = load i64, ptr %address, align 8
  %present = icmp ne i64 %count, 0
  br i1 %present, label %rank, label %advance

rank:
  call void @rank_id(i64 %id, i64 %count)
  br label %advance

advance:
  %next = add nuw i64 %id, 1
  %done = icmp eq i64 %next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define internal void @rank_sparse(ptr %sparse) {
entry:
  %length.ptr = getelementptr inbounds %Sparse, ptr %sparse, i32 0, i32 1
  %length = load i64, ptr %length.ptr, align 8
  %empty = icmp eq i64 %length, 0
  br i1 %empty, label %done, label %sort

sort:
  %array = load ptr, ptr %sparse, align 8
  call void @qsort(ptr %array, i64 %length, i64 8, ptr @compare_ids)
  br label %next.run

next.run:
  %first = phi i64 [ 0, %sort ], [ %index, %rank ]
  %first.ptr = getelementptr inbounds i64, ptr %array, i64 %first
  %id = load i64, ptr %first.ptr, align 8
  br label %run

run:
  %previous = phi i64 [ %first, %next.run ], [ %index, %check ]
  %index = add nuw i64 %previous, 1
  %end = icmp eq i64 %index, %length
  br i1 %end, label %rank, label %check

check:
  %address = getelementptr inbounds i64, ptr %array, i64 %index
  %candidate = load i64, ptr %address, align 8
  %same = icmp eq i64 %candidate, %id
  br i1 %same, label %run, label %rank

rank:
  %count = sub nuw i64 %index, %first
  call void @rank_id(i64 %id, i64 %count)
  br i1 %end, label %done, label %next.run

done:
  ret void
}

define internal i32 @compare_ids(ptr %a, ptr %b) {
entry:
  %left = load i64, ptr %a, align 8
  %right = load i64, ptr %b, align 8
  %greater = icmp ugt i64 %left, %right
  %less = icmp ult i64 %left, %right
  %positive = zext i1 %greater to i32
  %negative = zext i1 %less to i32
  %order = sub i32 %positive, %negative
  ret i32 %order
}

; NOTE: unsigned negation reverses the order of the positive counts
define internal void @rank_id(i64 %id, i64 %count) {
entry:
  %rare = sub i64 0, %count
  call void @rank_insert(ptr @most, i64 %count, i64 %id)
  call void @rank_insert(ptr @least, i64 %rare, i64 %id)
  ret void
}

; IDs arrive in ascending order; strict comparisons keep smallerID ties
define internal void @rank_insert(ptr %rank, i64 %priority, i64 %id) {
entry:
  %third.ptr = getelementptr inbounds %Rank, ptr %rank, i64 2
  %third = load i64, ptr %third.ptr, align 8
  %beats.third = icmp ugt i64 %priority, %third
  br i1 %beats.third, label %check.second, label %done

check.second:
  %second.ptr = getelementptr inbounds %Rank, ptr %rank, i64 1
  %second = load i64, ptr %second.ptr, align 8
  %beats.second = icmp ugt i64 %priority, %second
  br i1 %beats.second, label %check.first, label %store

check.first:
  %second.record = load %Rank, ptr %second.ptr, align 8
  store %Rank %second.record, ptr %third.ptr, align 8
  %first = load i64, ptr %rank, align 8
  %beats.first = icmp ugt i64 %priority, %first
  br i1 %beats.first, label %shift.first, label %store

shift.first:
  %first.record = load %Rank, ptr %rank, align 8
  store %Rank %first.record, ptr %second.ptr, align 8
  br label %store

store:
  %slot = phi ptr [ %third.ptr, %check.second ], [ %second.ptr, %check.first ], [ %rank, %shift.first ]
  %id.ptr = getelementptr inbounds %Rank, ptr %slot, i32 0, i32 1
  store i64 %priority, ptr %slot, align 8
  store i64 %id, ptr %id.ptr, align 8
  br label %done

done:
  ret void
}

define internal ptr @format_product(ptr %rank, ptr %end) {
entry:
  %a.ptr = getelementptr inbounds %Rank, ptr %rank, i64 0, i32 1
  %b.ptr = getelementptr inbounds %Rank, ptr %rank, i64 1, i32 1
  %c.ptr = getelementptr inbounds %Rank, ptr %rank, i64 2, i32 1
  %a = load i64, ptr %a.ptr, align 8
  %b = load i64, ptr %b.ptr, align 8
  %c = load i64, ptr %c.ptr, align 8
  %wide.a = zext i64 %a to i192
  %wide.b = zext i64 %b to i192
  %wide.c = zext i64 %c to i192
  %ab = mul nuw i192 %wide.a, %wide.b
  %product = mul nuw i192 %ab, %wide.c
  %low = trunc i192 %product to i64
  %upper = lshr i192 %product, 64
  %middle = trunc i192 %upper to i64
  %top = lshr i192 %product, 128
  %high = trunc i192 %top to i64
  %newline = getelementptr inbounds i8, ptr %end, i64 -1
  store i8 10, ptr %newline, align 1
  %wide = icmp ne i192 %upper, 0
  br i1 %wide, label %wide.loop, label %low.loop

wide.loop:
  %wide.cursor = phi ptr [ %newline, %entry ], [ %wide.next, %wide.loop ]
  %wide.low = phi i64 [ %low, %entry ], [ %q.low, %wide.loop ]
  %wide.middle = phi i64 [ %middle, %entry ], [ %q.middle, %wide.loop ]
  %wide.high = phi i64 [ %high, %entry ], [ %q.high, %wide.loop ]
  %q.high = udiv i64 %wide.high, 10
  %r.high = urem i64 %wide.high, 10
  %q.middle = call i64 @div10_limb(i64 %r.high, i64 %wide.middle)
  %middle.times.ten = mul i64 %q.middle, 10
  %r.middle = sub i64 %wide.middle, %middle.times.ten
  %q.low = call i64 @div10_limb(i64 %r.middle, i64 %wide.low)
  %low.times.ten = mul i64 %q.low, 10
  %r.low = sub i64 %wide.low, %low.times.ten
  %wide.digit = trunc i64 %r.low to i8
  %wide.ascii = add i8 %wide.digit, 48
  %wide.next = getelementptr inbounds i8, ptr %wide.cursor, i64 -1
  store i8 %wide.ascii, ptr %wide.next, align 1
  %remaining.upper = or i64 %q.high, %q.middle
  %still.wide = icmp ne i64 %remaining.upper, 0
  br i1 %still.wide, label %wide.loop, label %low.loop

low.loop:
  %cursor = phi ptr [ %newline, %entry ], [ %wide.next, %wide.loop ], [ %next, %low.loop ]
  %value = phi i64 [ %low, %entry ], [ %q.low, %wide.loop ], [ %quotient, %low.loop ]
  %quotient = udiv i64 %value, 10
  %remainder = urem i64 %value, 10
  %digit = trunc i64 %remainder to i8
  %ascii = add i8 %digit, 48
  %next = getelementptr inbounds i8, ptr %cursor, i64 -1
  store i8 %ascii, ptr %next, align 1
  %more = icmp ne i64 %quotient, 0
  br i1 %more, label %low.loop, label %done

done:
  ret ptr %next
}

define internal i64 @div10_limb(i64 %remainder, i64 %limb) {
entry:
  %carry = zext i64 %remainder to i128
  %high = shl i128 %carry, 64
  %low = zext i64 %limb to i128
  %value = or i128 %high, %low
  %quotient = udiv i128 %value, 10
  %result = trunc i128 %quotient to i64
  ret i64 %result
}

define internal i1 @is_interrupted() {
entry:
  %address = call ptr @__errno_location()
  %errno = load i32, ptr %address, align 4
  %interrupted = icmp eq i32 %errno, 4
  ret i1 %interrupted
}

define internal i1 @write_all(i32 %fd, ptr %start, i64 %length) {
entry:
  br label %write

write:
  %cursor = phi ptr [ %start, %entry ], [ %next, %advance ], [ %cursor, %retry ]
  %count = phi i64 [ %length, %entry ], [ %remaining, %advance ], [ %count, %retry ]
  %written = call i64 @write(i32 %fd, ptr %cursor, i64 %count)
  %progress = icmp sgt i64 %written, 0
  br i1 %progress, label %advance, label %check.error

check.error:
  %error = icmp slt i64 %written, 0
  br i1 %error, label %retry, label %failure

retry:
  %interrupted = call i1 @is_interrupted()
  br i1 %interrupted, label %write, label %failure

advance:
  %next = getelementptr inbounds i8, ptr %cursor, i64 %written
  %remaining = sub i64 %count, %written
  %done = icmp eq i64 %remaining, 0
  br i1 %done, label %success, label %write

success:
  ret i1 true

failure:
  ret i1 false
}
