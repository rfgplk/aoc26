; Day 3: Foggy Forest, LLVM IR for x86-64 Linux.
; Build: clang -O3 -Wno-override-module foggy_forest.ll -o foggy_forest_ir
; Run:   ./foggy_forest_ir < input.txt

target triple = "x86_64-unknown-linux-gnu"

%Counts = type { i64, i64, i1 }  ; Aligned squares, all squares, overflow.

@invalid_msg = private constant [46 x i8] c"error: expected a rectangular grid of # and .\0A"
@memory_msg = private constant [28 x i8] c"error: cannot allocate grid\0A"
@overflow_msg = private constant [36 x i8] c"error: square count exceeds 64 bits\0A"
@io_msg = private constant [28 x i8] c"error: input/output failure\0A"

declare i64 @read(i32, ptr, i64)
declare i64 @write(i32, ptr, i64)
declare ptr @__errno_location()
declare ptr @malloc(i64)
declare ptr @realloc(ptr, i64)
declare ptr @calloc(i64, i64)
declare void @free(ptr)
declare ptr @memchr(ptr, i32, i64)
declare i64 @llvm.ctpop.i64(i64)
declare i64 @llvm.fshr.i64(i64, i64, i64)
declare i64 @llvm.umin.i64(i64, i64)
declare { i64, i1 } @llvm.uadd.with.overflow.i64(i64, i64)

define i32 @main() {
entry:
  %length.slot = alloca i64, align 8
  %output = alloca [42 x i8], align 1
  %input = call ptr @read_grid(ptr %length.slot)
  %read.failed = icmp eq ptr %input, null
  br i1 %read.failed, label %failure, label %layout

layout:
  %length = load i64, ptr %length.slot, align 8
  %empty = icmp eq i64 %length, 0
  br i1 %empty, label %zero, label %first.line

zero:
  call void @free(ptr %input)
  br label %stdout

first.line:
  %end = getelementptr inbounds i8, ptr %input, i64 %length
  %first.lf = call ptr @memchr(ptr %input, i32 10, i64 %length)
  %has.lf = icmp ne ptr %first.lf, null
  %line.end = select i1 %has.lf, ptr %first.lf, ptr %end
  %blank.line = icmp eq ptr %input, %line.end
  br i1 %blank.line, label %invalid.layout, label %dimensions

dimensions:
  %before.lf = getelementptr inbounds i8, ptr %line.end, i64 -1
  %last.byte = load i8, ptr %before.lf, align 1
  %has.cr = icmp eq i8 %last.byte, 13
  %crlf = and i1 %has.lf, %has.cr
  %cr.width = zext i1 %crlf to i64
  %line.address = ptrtoint ptr %line.end to i64
  %input.address = ptrtoint ptr %input to i64
  %line.length = sub i64 %line.address, %input.address
  %width = sub nuw i64 %line.length, %cr.width
  %input.stride = add nuw i64 %line.length, 1
  %full.rows = udiv i64 %length, %input.stride
  %tail = urem i64 %length, %input.stride
  %no.tail = icmp eq i64 %tail, 0
  %last.row = icmp eq i64 %tail, %width
  %valid.tail = or i1 %no.tail, %last.row
  %nonempty.row = icmp ne i64 %width, 0
  %valid.layout = and i1 %valid.tail, %nonempty.row
  br i1 %valid.layout, label %allocate, label %invalid.layout

allocate:
  %extra.row = zext i1 %last.row to i64
  %height = add nuw i64 %full.rows, %extra.row
  %last.column = sub nuw i64 %width, 1
  %last.word = lshr i64 %last.column, 6
  %row.words = add nuw i64 %last.word, 2
  %row.bytes = shl nuw i64 %row.words, 3
  ; Each packed row ends in a zero guard word for cross-word shifts.
  %rows = call ptr @calloc(i64 %height, i64 %row.bytes)
  %allocated = icmp ne ptr %rows, null
  br i1 %allocated, label %pack, label %memory.error

pack:
  %valid = call i1 @pack_rows(ptr %input, ptr %end, ptr %rows, i64 %width, i64 %input.stride, i64 %row.words, i1 %crlf)
  call void @free(ptr %input)
  br i1 %valid, label %dispatch, label %invalid.rows

dispatch:
  %cpu = call { i32, i32, i32, i32 } asm sideeffect "cpuid", "={ax},={bx},={cx},={dx},{ax}"(i32 1)
  %features = extractvalue { i32, i32, i32, i32 } %cpu, 2
  %popcnt.bit = and i32 %features, 8388608
  %has.popcnt = icmp ne i32 %popcnt.bit, 0
  br i1 %has.popcnt, label %hardware, label %software

hardware:
  %fast = call %Counts @count_popcnt(ptr %rows, i64 %width, i64 %height, i64 %row.words)
  br label %counted

software:
  %portable = call %Counts @count_squares(ptr %rows, i64 %width, i64 %height, i64 %row.words)
  br label %counted

counted:
  %result = phi %Counts [ %fast, %hardware ], [ %portable, %software ]
  call void @free(ptr %rows)
  %overflow = extractvalue %Counts %result, 2
  br i1 %overflow, label %overflow.error, label %stdout

stdout:
  %answers = phi %Counts [ zeroinitializer, %zero ], [ %result, %counted ]
  %aligned = extractvalue %Counts %answers, 0
  %all = extractvalue %Counts %answers, 1
  %output.end = getelementptr inbounds i8, ptr %output, i64 42
  %second = call ptr @format_count(i64 %all, ptr %output.end)
  %start = call ptr @format_count(i64 %aligned, ptr %second)
  %end.address = ptrtoint ptr %output.end to i64
  %start.address = ptrtoint ptr %start to i64
  %size = sub i64 %end.address, %start.address
  %written = call i1 @write_all(i32 1, ptr %start, i64 %size)
  br i1 %written, label %success, label %io.error

success:
  ret i32 0

invalid.layout:
  call void @free(ptr %input)
  br label %invalid

invalid.rows:
  call void @free(ptr %rows)
  br label %invalid

invalid:
  %invalid.status = call i32 @report_error(ptr @invalid_msg, i64 46)
  ret i32 %invalid.status

memory.error:
  call void @free(ptr %input)
  %memory.status = call i32 @report_error(ptr @memory_msg, i64 28)
  ret i32 %memory.status

overflow.error:
  %overflow.status = call i32 @report_error(ptr @overflow_msg, i64 36)
  ret i32 %overflow.status

io.error:
  %io.status = call i32 @report_error(ptr @io_msg, i64 28)
  ret i32 %io.status

failure:
  ret i32 1
}

define internal ptr @read_grid(ptr %length.slot) {
entry:
  %initial = call ptr @malloc(i64 65536)
  %allocated = icmp ne ptr %initial, null
  br i1 %allocated, label %read, label %memory.error

read:
  %input = phi ptr [ %initial, %entry ], [ %input, %read.error ], [ %input, %advance ], [ %grown, %resize ]
  %capacity = phi i64 [ 65536, %entry ], [ %capacity, %read.error ], [ %capacity, %advance ], [ %new.capacity, %resize ]
  %length = phi i64 [ 0, %entry ], [ %length, %read.error ], [ %next.length, %advance ], [ %next.length, %resize ]
  %cursor = getelementptr inbounds i8, ptr %input, i64 %length
  %available = sub nuw i64 %capacity, %length
  %received = call i64 @read(i32 0, ptr %cursor, i64 %available)
  switch i64 %received, label %advance [
    i64 -1, label %read.error
    i64 0, label %eof
  ]

read.error:
  %interrupted = call i1 @is_interrupted()
  br i1 %interrupted, label %read, label %io.error

advance:
  %next.length = add nuw i64 %length, %received
  %full = icmp eq i64 %next.length, %capacity
  br i1 %full, label %grow, label %read

grow:
  %new.capacity = shl nuw i64 %capacity, 1
  %too.large = icmp slt i64 %new.capacity, 0
  br i1 %too.large, label %memory.error, label %resize

resize:
  %grown = call ptr @realloc(ptr %input, i64 %new.capacity)
  %resized = icmp ne ptr %grown, null
  br i1 %resized, label %read, label %memory.error

eof:
  store i64 %length, ptr %length.slot, align 8
  ret ptr %input

memory.error:
  %old = phi ptr [ null, %entry ], [ %input, %grow ], [ %input, %resize ]
  call void @free(ptr %old)
  call i32 @report_error(ptr @memory_msg, i64 28)
  ret ptr null

io.error:
  call void @free(ptr %input)
  call i32 @report_error(ptr @io_msg, i64 28)
  ret ptr null
}

define internal i1 @pack_rows(ptr %input, ptr %end, ptr %rows, i64 %width, i64 %stride, i64 %row.words, i1 %crlf) {
entry:
  br label %row

row:
  %source = phi ptr [ %input, %entry ], [ %next.source, %advance ]
  %dest = phi ptr [ %rows, %entry ], [ %next.dest, %advance ]
  %valid = call i1 @pack_row(ptr %source, ptr %dest, i64 %width)
  br i1 %valid, label %separator, label %invalid

separator:
  %at = getelementptr inbounds i8, ptr %source, i64 %width
  %unterminated = icmp eq ptr %at, %end
  br i1 %unterminated, label %done, label %check.ending

check.ending:
  br i1 %crlf, label %check.crlf, label %check.lf

check.crlf:
  %ending.crlf = load i16, ptr %at, align 1
  %valid.crlf = icmp eq i16 %ending.crlf, 2573
  br i1 %valid.crlf, label %advance, label %invalid

check.lf:
  %ending.lf = load i8, ptr %at, align 1
  %valid.lf = icmp eq i8 %ending.lf, 10
  br i1 %valid.lf, label %advance, label %invalid

advance:
  %next.source = getelementptr inbounds i8, ptr %source, i64 %stride
  %next.dest = getelementptr inbounds i64, ptr %dest, i64 %row.words
  %finished = icmp eq ptr %next.source, %end
  br i1 %finished, label %done, label %row

done:
  ret i1 true

invalid:
  ret i1 false
}

define internal i1 @pack_row(ptr %source, ptr %dest, i64 %width) {
entry:
  br label %vector

vector:
  %offset = phi i64 [ 0, %entry ], [ %next.offset, %store ]
  %remaining = sub nuw i64 %width, %offset
  %full = icmp uge i64 %remaining, 16
  br i1 %full, label %decode, label %tail

decode:
  %address = getelementptr inbounds i8, ptr %source, i64 %offset
  %bytes = load <16 x i8>, ptr %address, align 1
  %trees = icmp eq <16 x i8> %bytes, <i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35, i8 35>
  %ground = icmp eq <16 x i8> %bytes, <i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46, i8 46>
  %known = or <16 x i1> %trees, %ground
  %known.mask = bitcast <16 x i1> %known to i16
  %valid = icmp eq i16 %known.mask, -1
  br i1 %valid, label %store, label %invalid

store:
  %mask = bitcast <16 x i1> %trees to i16
  %byte.offset = lshr i64 %offset, 3
  %out = getelementptr inbounds i8, ptr %dest, i64 %byte.offset
  store i16 %mask, ptr %out, align 2
  %next.offset = add nuw i64 %offset, 16
  br label %vector

tail:
  %empty.tail = icmp eq i64 %remaining, 0
  br i1 %empty.tail, label %done, label %cell

cell:
  %index = phi i64 [ 0, %tail ], [ %next.index, %pack.cell ]
  %bits = phi i16 [ 0, %tail ], [ %next.bits, %pack.cell ]
  %column = add nuw i64 %offset, %index
  %cell.address = getelementptr inbounds i8, ptr %source, i64 %column
  %byte = load i8, ptr %cell.address, align 1
  %tree = icmp eq i8 %byte, 35
  %ground.cell = icmp eq i8 %byte, 46
  %valid.cell = or i1 %tree, %ground.cell
  br i1 %valid.cell, label %pack.cell, label %invalid

pack.cell:
  %bit = zext i1 %tree to i16
  %shift = trunc i64 %index to i16
  %shifted = shl i16 %bit, %shift
  %next.bits = or i16 %bits, %shifted
  %next.index = add nuw i64 %index, 1
  %finished = icmp eq i64 %next.index, %remaining
  br i1 %finished, label %store.tail, label %cell

store.tail:
  %tail.offset = lshr i64 %offset, 3
  %tail.out = getelementptr inbounds i8, ptr %dest, i64 %tail.offset
  store i16 %next.bits, ptr %tail.out, align 2
  br label %done

done:
  ret i1 true

invalid:
  ret i1 false
}

define internal %Counts @count_popcnt(ptr %rows, i64 %width, i64 %height, i64 %row.words) noinline "target-features"="+popcnt" {
entry:
  %result = call %Counts @count_squares(ptr %rows, i64 %width, i64 %height, i64 %row.words)
  ret %Counts %result
}

define internal %Counts @count_squares(ptr %rows, i64 %width, i64 %height, i64 %row.words) alwaysinline {
entry:
  %aligned = call { i64, i1 } @count_aligned(ptr %rows, i64 %width, i64 %height, i64 %row.words)
  %part.one = extractvalue { i64, i1 } %aligned, 0
  %overflow = extractvalue { i64, i1 } %aligned, 1
  br i1 %overflow, label %failed, label %rotated

rotated:
  %all = call { i64, i1 } @count_rotated(ptr %rows, i64 %width, i64 %height, i64 %row.words, i64 %part.one)
  %part.two = extractvalue { i64, i1 } %all, 0
  %all.overflow = extractvalue { i64, i1 } %all, 1
  %first = insertvalue %Counts poison, i64 %part.one, 0
  %both = insertvalue %Counts %first, i64 %part.two, 1
  %result = insertvalue %Counts %both, i1 %all.overflow, 2
  ret %Counts %result

failed:
  ret %Counts { i64 0, i64 0, i1 true }
}

define internal { i64, i1 } @count_aligned(ptr %rows, i64 %width, i64 %height, i64 %row.words) alwaysinline {
entry:
  %limit = call i64 @llvm.umin.i64(i64 %width, i64 %height)
  %total.words = mul nuw i64 %height, %row.words
  %end = getelementptr inbounds i64, ptr %rows, i64 %total.words
  br label %side

side:
  %distance = phi i64 [ 1, %entry ], [ %next.distance, %next.side ]
  %total = phi i64 [ 0, %entry ], [ %next.sum, %next.side ]
  %fits = icmp ult i64 %distance, %limit
  br i1 %fits, label %first.pair, label %done

first.pair:
  %bottom.offset = mul nuw i64 %distance, %row.words
  %first.bottom = getelementptr inbounds i64, ptr %rows, i64 %bottom.offset
  %whole.shift = lshr i64 %distance, 6
  %remaining = sub nuw i64 %width, %distance
  %last.column = sub nuw i64 %remaining, 1
  %last.word = lshr i64 %last.column, 6
  br label %pair

pair:
  %top = phi ptr [ %rows, %first.pair ], [ %next.top, %next.pair ]
  %bottom = phi ptr [ %first.bottom, %first.pair ], [ %next.bottom, %next.pair ]
  %subtotal = phi i64 [ %total, %first.pair ], [ %next.sum, %next.pair ]
  br label %word

word:
  %index = phi i64 [ 0, %pair ], [ %next.index, %next.word ]
  %sum = phi i64 [ %subtotal, %pair ], [ %next.sum, %next.word ]
  %right.index = add nuw i64 %index, %whole.shift
  %top.left = getelementptr inbounds i64, ptr %top, i64 %index
  %bottom.left = getelementptr inbounds i64, ptr %bottom, i64 %index
  %top.right = getelementptr inbounds i64, ptr %top, i64 %right.index
  %bottom.right = getelementptr inbounds i64, ptr %bottom, i64 %right.index
  %top.high = getelementptr inbounds i64, ptr %top.right, i64 1
  %bottom.high = getelementptr inbounds i64, ptr %bottom.right, i64 1
  %left = call i64 @common_word(ptr %top.left, ptr %bottom.left)
  %right = call i64 @common_word(ptr %top.right, ptr %bottom.right)
  %high = call i64 @common_word(ptr %top.high, ptr %bottom.high)
  ; A set bit survives if both rows have a tree at x and x + distance.
  %shifted = call i64 @llvm.fshr.i64(i64 %high, i64 %right, i64 %distance)
  %squares = and i64 %left, %shifted
  %found = call i64 @llvm.ctpop.i64(i64 %squares)
  %added = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 %sum, i64 %found)
  %next.sum = extractvalue { i64, i1 } %added, 0
  %overflow = extractvalue { i64, i1 } %added, 1
  br i1 %overflow, label %failed, label %next.word

next.word:
  %next.index = add nuw i64 %index, 1
  %more.words = icmp ule i64 %next.index, %last.word
  br i1 %more.words, label %word, label %next.pair

next.pair:
  %next.top = getelementptr inbounds i64, ptr %top, i64 %row.words
  %next.bottom = getelementptr inbounds i64, ptr %bottom, i64 %row.words
  %more.pairs = icmp ne ptr %next.bottom, %end
  br i1 %more.pairs, label %pair, label %next.side

next.side:
  %next.distance = add nuw i64 %distance, 1
  br label %side

done:
  %result = insertvalue { i64, i1 } zeroinitializer, i64 %total, 0
  ret { i64, i1 } %result

failed:
  ret { i64, i1 } { i64 0, i1 true }
}

define internal { i64, i1 } @count_rotated(ptr %rows, i64 %width, i64 %height, i64 %row.words, i64 %aligned) alwaysinline {
entry:
  %limit = call i64 @llvm.umin.i64(i64 %width, i64 %height)
  br label %span

span:
  %side = phi i64 [ 2, %entry ], [ %next.side, %next.span ]
  %total = phi i64 [ %aligned, %entry ], [ %updated, %next.span ]
  %fits = icmp ult i64 %side, %limit
  br i1 %fits, label %span.setup, label %done

span.setup:
  %remaining = sub nuw i64 %width, %side
  %last.column = sub nuw i64 %remaining, 1
  %last.word = lshr i64 %last.column, 6
  %side.words = lshr i64 %side, 6
  %bottom.row = mul nuw i64 %side, %row.words
  br label %orientation

orientation:
  %a = phi i64 [ 1, %span.setup ], [ %next.a, %next.orientation ]
  %orientation.sum = phi i64 [ %total, %span.setup ], [ %updated, %next.orientation ]
  ; For side = a + b, the top, left, right, and bottom corners are
  ; (a, 0), (0, b), (side, a), and (b, side) within the bounding box.
  %b = sub nuw i64 %side, %a
  %a.words = lshr i64 %a, 6
  %b.words = lshr i64 %b, 6
  %left.row = mul nuw i64 %b, %row.words
  %right.row = mul nuw i64 %a, %row.words
  %right.start = add nuw i64 %right.row, %side.words
  %bottom.start = add nuw i64 %bottom.row, %b.words
  %first.top = getelementptr inbounds i64, ptr %rows, i64 %a.words
  %first.left = getelementptr inbounds i64, ptr %rows, i64 %left.row
  %first.right = getelementptr inbounds i64, ptr %rows, i64 %right.start
  %first.bottom = getelementptr inbounds i64, ptr %rows, i64 %bottom.start
  %left.limit = sub nuw i64 %height, %a
  %end.offset = mul nuw i64 %left.limit, %row.words
  %end.left = getelementptr inbounds i64, ptr %rows, i64 %end.offset
  br label %placement

placement:
  %top = phi ptr [ %first.top, %orientation ], [ %next.top, %next.placement ]
  %left = phi ptr [ %first.left, %orientation ], [ %next.left, %next.placement ]
  %right = phi ptr [ %first.right, %orientation ], [ %next.right, %next.placement ]
  %bottom = phi ptr [ %first.bottom, %orientation ], [ %next.bottom, %next.placement ]
  %placement.sum = phi i64 [ %orientation.sum, %orientation ], [ %updated, %next.placement ]
  br label %word

word:
  %index = phi i64 [ 0, %placement ], [ %next.index, %next.word ]
  %sum = phi i64 [ %placement.sum, %placement ], [ %updated, %next.word ]
  %left.address = getelementptr inbounds i64, ptr %left, i64 %index
  %left.bits = load i64, ptr %left.address, align 8
  %right.bits = call i64 @shifted_word(ptr %right, i64 %index, i64 %side)
  %horizontal = and i64 %left.bits, %right.bits
  %has.candidates = icmp ne i64 %horizontal, 0
  br i1 %has.candidates, label %match, label %next.word

match:
  %top.bits = call i64 @shifted_word(ptr %top, i64 %index, i64 %a)
  %bottom.bits = call i64 @shifted_word(ptr %bottom, i64 %index, i64 %b)
  %vertical = and i64 %top.bits, %bottom.bits
  %squares = and i64 %horizontal, %vertical
  %found = call i64 @llvm.ctpop.i64(i64 %squares)
  %added = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 %sum, i64 %found)
  %added.sum = extractvalue { i64, i1 } %added, 0
  %overflow = extractvalue { i64, i1 } %added, 1
  br i1 %overflow, label %failed, label %next.word

next.word:
  %updated = phi i64 [ %sum, %word ], [ %added.sum, %match ]
  %next.index = add nuw i64 %index, 1
  %more.words = icmp ule i64 %next.index, %last.word
  br i1 %more.words, label %word, label %next.placement

next.placement:
  %next.top = getelementptr inbounds i64, ptr %top, i64 %row.words
  %next.left = getelementptr inbounds i64, ptr %left, i64 %row.words
  %next.right = getelementptr inbounds i64, ptr %right, i64 %row.words
  %next.bottom = getelementptr i64, ptr %bottom, i64 %row.words
  %more.placements = icmp ne ptr %next.left, %end.left
  br i1 %more.placements, label %placement, label %next.orientation

next.orientation:
  %next.a = add nuw i64 %a, 1
  %more.orientations = icmp ult i64 %next.a, %side
  br i1 %more.orientations, label %orientation, label %next.span

next.span:
  %next.side = add nuw i64 %side, 1
  br label %span

done:
  %result = insertvalue { i64, i1 } zeroinitializer, i64 %total, 0
  ret { i64, i1 } %result

failed:
  ret { i64, i1 } { i64 0, i1 true }
}

define internal i64 @shifted_word(ptr %row, i64 %index, i64 %shift) alwaysinline {
entry:
  %low = getelementptr inbounds i64, ptr %row, i64 %index
  %high = getelementptr inbounds i64, ptr %low, i64 1
  %low.bits = load i64, ptr %low, align 8
  %high.bits = load i64, ptr %high, align 8
  %bits = call i64 @llvm.fshr.i64(i64 %high.bits, i64 %low.bits, i64 %shift)
  ret i64 %bits
}

define internal i64 @common_word(ptr %top, ptr %bottom) alwaysinline {
entry:
  %a = load i64, ptr %top, align 8
  %b = load i64, ptr %bottom, align 8
  %common = and i64 %a, %b
  ret i64 %common
}

define internal ptr @format_count(i64 %count, ptr %end) {
entry:
  %newline = getelementptr inbounds i8, ptr %end, i64 -1
  store i8 10, ptr %newline, align 1
  br label %digits

digits:
  %cursor = phi ptr [ %newline, %entry ], [ %next, %digits ]
  %value = phi i64 [ %count, %entry ], [ %quotient, %digits ]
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

define internal i32 @report_error(ptr %message, i64 %length) {
entry:
  call i1 @write_all(i32 2, ptr %message, i64 %length)
  ret i32 1
}
