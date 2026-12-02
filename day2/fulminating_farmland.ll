; Day 2: Fulminating Farmland, LLVM IR for x86-64 Linux.
; Build: clang -O3 -Wno-override-module fulminating_farmland.ll -o fulminating_farmland_ir
; Run:   ./fulminating_farmland_ir < input.txt

target triple = "x86_64-unknown-linux-gnu"

; Cycles crossed, instruction count, final rank, and minimum non-red rank
; minus one (255 if there are no non-red instructions).
%Scan = type { i64, i64, i8, i8 }

@input = internal global [65536 x i8] zeroinitializer, align 64
@ranks = private constant [26 x i8] c"\FF\04\FF\FF\FF\FF\03\FF\FF\FF\FF\FF\FF\FF\01\FF\FF\00\FF\FF\FF\05\FF\FF\02\FF"
@invalid_msg = private constant [36 x i8] c"error: expected roygbv instructions\0A"
@overflow_msg = private constant [32 x i8] c"error: distance exceeds 64 bits\0A"
@io_msg = private constant [28 x i8] c"error: input/output failure\0A"

declare i64 @read(i32, ptr, i64)
declare i64 @write(i32, ptr, i64)
declare ptr @__errno_location()
declare i32 @llvm.ctpop.i32(i32)
declare i8 @llvm.umin.i8(i8, i8)
declare <32 x i8> @llvm.umin.v32i8(<32 x i8>, <32 x i8>)
declare i8 @llvm.vector.reduce.umin.v32i8(<32 x i8>)
declare { i64, i1 } @llvm.uadd.with.overflow.i64(i64, i64)
declare { i64, i1 } @llvm.umul.with.overflow.i64(i64, i64)

define i32 @main() {
entry:
  %output = alloca [42 x i8], align 1
  br label %read

read:
  %cycles = phi i64 [ 0, %entry ], [ %cycles, %read.error ], [ %next.cycles, %accumulate ]
  %instructions = phi i64 [ 0, %entry ], [ %instructions, %read.error ], [ %next.instructions, %accumulate ]
  %last = phi i8 [ 0, %entry ], [ %last, %read.error ], [ %next.last, %accumulate ]
  %lowest = phi i8 [ -1, %entry ], [ %lowest, %read.error ], [ %next.lowest, %accumulate ]
  %length = call i64 @read(i32 0, ptr @input, i64 65536)
  switch i64 %length, label %scan [
    i64 -1, label %read.error
    i64 0, label %finish
  ]

read.error:
  %interrupted = call i1 @is_interrupted()
  br i1 %interrupted, label %read, label %io.error

scan:
  %scanned = call %Scan @scan_chunk(i64 %length, i8 %last)
  %next.last = extractvalue %Scan %scanned, 2
  %valid = icmp sge i8 %next.last, 0
  br i1 %valid, label %accumulate, label %invalid

accumulate:
  %crossed = extractvalue %Scan %scanned, 0
  %cycle.sum = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 %cycles, i64 %crossed)
  %next.cycles = extractvalue { i64, i1 } %cycle.sum, 0
  %cycle.overflow = extractvalue { i64, i1 } %cycle.sum, 1
  %scanned.instructions = extractvalue %Scan %scanned, 1
  %instruction.sum = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 %instructions, i64 %scanned.instructions)
  %next.instructions = extractvalue { i64, i1 } %instruction.sum, 0
  %instruction.overflow = extractvalue { i64, i1 } %instruction.sum, 1
  %scanned.lowest = extractvalue %Scan %scanned, 3
  %next.lowest = call i8 @llvm.umin.i8(i8 %lowest, i8 %scanned.lowest)
  %count.overflow = or i1 %cycle.overflow, %instruction.overflow
  br i1 %count.overflow, label %overflow, label %read

finish:
  %has.nonred = icmp ne i8 %lowest, -1
  %greedy.ascents = zext i1 %has.nonred to i64
  %greedy.cycles = sub nuw i64 %instructions, %greedy.ascents
  %greedy.last = add i8 %lowest, 1
  %original = call { i64, i1 } @distance(i64 %cycles, i8 %last)
  %greedy = call { i64, i1 } @distance(i64 %greedy.cycles, i8 %greedy.last)
  %original.overflow = extractvalue { i64, i1 } %original, 1
  %greedy.overflow = extractvalue { i64, i1 } %greedy, 1
  %too.far = or i1 %original.overflow, %greedy.overflow
  br i1 %too.far, label %overflow, label %stdout

stdout:
  %original.distance = extractvalue { i64, i1 } %original, 0
  %greedy.distance = extractvalue { i64, i1 } %greedy, 0
  %end = getelementptr inbounds i8, ptr %output, i64 42
  %greedy.start = call ptr @format_distance(i64 %greedy.distance, ptr %end)
  %start = call ptr @format_distance(i64 %original.distance, ptr %greedy.start)
  %end.address = ptrtoint ptr %end to i64
  %start.address = ptrtoint ptr %start to i64
  %size = sub i64 %end.address, %start.address
  %written = call i1 @write_all(i32 1, ptr %start, i64 %size)
  br i1 %written, label %success, label %io.error

success:
  ret i32 0

invalid:
  br label %error

overflow:
  br label %error

io.error:
  br label %error

error:
  %message = phi ptr [ @invalid_msg, %invalid ], [ @overflow_msg, %overflow ], [ @io_msg, %io.error ]
  %message.size = phi i64 [ 36, %invalid ], [ 32, %overflow ], [ 28, %io.error ]
  call i1 @write_all(i32 2, ptr %message, i64 %message.size)
  ret i32 1
}

define internal %Scan @scan_chunk(i64 %length, i8 %initial) {
entry:
  %first.prior = insertelement <32 x i8> poison, i8 %initial, i32 31
  %rank.bias = call <32 x i8> @splat_byte(i8 -1)
  %twos.value = call <32 x i8> @splat_byte(i8 2)
  %fours.value = call <32 x i8> @splat_byte(i8 4)
  br label %vector

vector:
  %offset = phi i64 [ 0, %entry ], [ %vector.next, %count ]
  %ascending = phi i64 [ 0, %entry ], [ %vector.ascending, %count ]
  %prior = phi <32 x i8> [ %first.prior, %entry ], [ %current, %count ]
  %vector.lowest = phi <32 x i8> [ %rank.bias, %entry ], [ %vector.min, %count ]
  %remaining = sub i64 %length, %offset
  %full = icmp uge i64 %remaining, 32
  br i1 %full, label %decode, label %tail

decode:
  %address = getelementptr inbounds i8, ptr @input, i64 %offset
  %bytes = load <32 x i8>, ptr %address, align 1
  %red = call <32 x i1> @match_color(<32 x i8> %bytes, i8 114)
  %orange = call <32 x i1> @match_color(<32 x i8> %bytes, i8 111)
  %yellow = call <32 x i1> @match_color(<32 x i8> %bytes, i8 121)
  %green = call <32 x i1> @match_color(<32 x i8> %bytes, i8 103)
  %blue = call <32 x i1> @match_color(<32 x i8> %bytes, i8 98)
  %violet = call <32 x i1> @match_color(<32 x i8> %bytes, i8 118)
  %odd.lower = or <32 x i1> %orange, %green
  %odd = or <32 x i1> %odd.lower, %violet
  %middle = or <32 x i1> %yellow, %green
  %high = or <32 x i1> %blue, %violet
  %known.low = or <32 x i1> %odd, %middle
  %known.high = or <32 x i1> %high, %red
  %known = or <32 x i1> %known.low, %known.high
  %mask = bitcast <32 x i1> %known to i32
  %valid = icmp eq i32 %mask, -1
  br i1 %valid, label %count, label %tail

count:
  %ones = zext <32 x i1> %odd to <32 x i8>
  %twos = select <32 x i1> %middle, <32 x i8> %twos.value, <32 x i8> zeroinitializer
  %fours = select <32 x i1> %high, <32 x i8> %fours.value, <32 x i8> zeroinitializer
  %low = or <32 x i8> %ones, %twos
  %current = or <32 x i8> %low, %fours
  %biased = add <32 x i8> %current, %rank.bias
  %vector.min = call <32 x i8> @llvm.umin.v32i8(<32 x i8> %vector.lowest, <32 x i8> %biased)
  %previous = shufflevector <32 x i8> %current, <32 x i8> %prior, <32 x i32> <i32 63, i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15, i32 16, i32 17, i32 18, i32 19, i32 20, i32 21, i32 22, i32 23, i32 24, i32 25, i32 26, i32 27, i32 28, i32 29, i32 30>
  %rises = icmp sgt <32 x i8> %current, %previous
  %rise.mask = bitcast <32 x i1> %rises to i32
  %rise.count = call i32 @llvm.ctpop.i32(i32 %rise.mask)
  %rise.count.wide = zext i32 %rise.count to i64
  %vector.ascending = add nuw i64 %ascending, %rise.count.wide
  %vector.next = add nuw i64 %offset, 32
  br label %vector

tail:
  %prior.last = extractelement <32 x i8> %prior, i32 31
  %cycles = sub nuw i64 %offset, %ascending
  %prior.lowest = call i8 @llvm.vector.reduce.umin.v32i8(<32 x i8> %vector.lowest)
  br label %scalar

scalar:
  %index = phi i64 [ %offset, %tail ], [ %next, %count.one ], [ %next, %separator ]
  %subtotal = phi i64 [ %cycles, %tail ], [ %new.subtotal, %count.one ], [ %subtotal, %separator ]
  %instructions = phi i64 [ %offset, %tail ], [ %new.instructions, %count.one ], [ %instructions, %separator ]
  %last = phi i8 [ %prior.last, %tail ], [ %rank, %count.one ], [ %last, %separator ]
  %lowest = phi i8 [ %prior.lowest, %tail ], [ %new.lowest, %count.one ], [ %lowest, %separator ]
  %done = icmp eq i64 %index, %length
  br i1 %done, label %finish, label %load

load:
  %current.ptr = getelementptr inbounds i8, ptr @input, i64 %index
  %byte = load i8, ptr %current.ptr, align 1
  %next = add nuw i64 %index, 1
  %letter.index = sub i8 %byte, 97
  %letter = icmp ult i8 %letter.index, 26
  br i1 %letter, label %lookup, label %separator

lookup:
  %table.index = zext i8 %letter.index to i64
  %rank.ptr = getelementptr inbounds i8, ptr @ranks, i64 %table.index
  %rank = load i8, ptr %rank.ptr, align 1
  %valid.rank = icmp sge i8 %rank, 0
  br i1 %valid.rank, label %count.one, label %invalid

count.one:
  %wrap.one = icmp ule i8 %rank, %last
  %increment = zext i1 %wrap.one to i64
  %new.subtotal = add nuw i64 %subtotal, %increment
  %new.instructions = add nuw i64 %instructions, 1
  %biased.one = add i8 %rank, -1
  %new.lowest = call i8 @llvm.umin.i8(i8 %lowest, i8 %biased.one)
  br label %scalar

separator:
  %space = icmp eq i8 %byte, 32
  %control.index = sub i8 %byte, 9
  %control = icmp ule i8 %control.index, 4
  %whitespace = or i1 %space, %control
  br i1 %whitespace, label %scalar, label %invalid

finish:
  %cycle.result = insertvalue %Scan poison, i64 %subtotal, 0
  %count.result = insertvalue %Scan %cycle.result, i64 %instructions, 1
  %rank.result = insertvalue %Scan %count.result, i8 %last, 2
  %result = insertvalue %Scan %rank.result, i8 %lowest, 3
  ret %Scan %result

invalid:
  ret %Scan { i64 0, i64 0, i8 -1, i8 -1 }
}

define internal <32 x i1> @match_color(<32 x i8> %bytes, i8 %color) alwaysinline {
entry:
  %broadcast = call <32 x i8> @splat_byte(i8 %color)
  %matches = icmp eq <32 x i8> %bytes, %broadcast
  ret <32 x i1> %matches
}

define internal <32 x i8> @splat_byte(i8 %byte) alwaysinline {
entry:
  %first = insertelement <32 x i8> poison, i8 %byte, i32 0
  %broadcast = shufflevector <32 x i8> %first, <32 x i8> poison, <32 x i32> zeroinitializer
  ret <32 x i8> %broadcast
}

define internal { i64, i1 } @distance(i64 %cycles, i8 %last) {
entry:
  %base = call { i64, i1 } @llvm.umul.with.overflow.i64(i64 %cycles, i64 6)
  %base.distance = extractvalue { i64, i1 } %base, 0
  %base.overflow = extractvalue { i64, i1 } %base, 1
  %final.rank = zext i8 %last to i64
  %full = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 %base.distance, i64 %final.rank)
  %total = extractvalue { i64, i1 } %full, 0
  %full.overflow = extractvalue { i64, i1 } %full, 1
  %too.far = or i1 %base.overflow, %full.overflow
  %value = insertvalue { i64, i1 } poison, i64 %total, 0
  %result = insertvalue { i64, i1 } %value, i1 %too.far, 1
  ret { i64, i1 } %result
}

define internal ptr @format_distance(i64 %distance, ptr %end) {
entry:
  %newline = getelementptr inbounds i8, ptr %end, i64 -1
  store i8 10, ptr %newline, align 1
  br label %digits

digits:
  %cursor = phi ptr [ %newline, %entry ], [ %next, %digits ]
  %value = phi i64 [ %distance, %entry ], [ %quotient, %digits ]
  %quotient = udiv i64 %value, 10
  %remainder = urem i64 %value, 10
  %digit = trunc i64 %remainder to i8
  %ascii = add i8 %digit, 48
  %next = getelementptr inbounds i8, ptr %cursor, i64 -1
  store i8 %ascii, ptr %next, align 1
  %more = icmp ne i64 %quotient, 0
  br i1 %more, label %digits, label %done

done:
  ret ptr %next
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
