//! The arguments of a program as Windows takes them: one line, which each program takes apart.
const std = @import("std");
const Allocator = std.mem.Allocator;

/// `arguments` as one line, each quoted as a program of C's reads it, and only where it has to be:
/// the system's shell reads the line for itself, and takes a quoted `/c` for no switch.
pub fn of(arena: Allocator, arguments: []const []const u8) ![:0]u16 {
    var line: std.ArrayList(u8) = .empty;
    for (arguments, 0..) |argument, at| {
        if (at != 0) try line.append(arena, ' ');
        if (isPlain(argument)) {
            try line.appendSlice(arena, argument);
            continue;
        }
        try line.append(arena, '"');
        var slashes: usize = 0;
        for (argument) |byte| {
            if (byte == '"') try line.appendNTimes(arena, '\\', slashes + 1);
            slashes = if (byte == '\\') slashes + 1 else 0;
            try line.append(arena, byte);
        }
        try line.appendNTimes(arena, '\\', slashes);
        try line.append(arena, '"');
    }
    return std.unicode.wtf8ToWtf16LeAllocZ(arena, line.items);
}

/// Whether `argument` stands as it is: there is some of it, and nothing in it parts or quotes.
fn isPlain(argument: []const u8) bool {
    for (argument) |byte| if (byte <= ' ' or byte == '"') return false;
    return argument.len != 0;
}

test "a line is taken apart into the arguments it was made of" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const given = [_][]const u8{ "C:\\a b\\tool.exe", "", "a b", "a\"b", "a\\", "a\\\"", "\\\\server\\x y\\", "tab\there", "%PATH% ^& |" };
    const line = try of(arena.allocator(), &given);
    var each = try std.process.Args.Iterator.Windows.init(arena.allocator(), line);
    for (given) |argument| try std.testing.expectEqualStrings(argument, each.next().?);
    try std.testing.expectEqual(null, each.next());
}

test "the system's shell is given its switch as one, and what it is to do in quotes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const line = try of(arena.allocator(), &.{ "C:\\Windows\\System32\\cmd.exe", "/c", "echo a> made & echo b> ..\\made" });
    const said = try std.unicode.wtf16LeToWtf8Alloc(arena.allocator(), line);
    try std.testing.expectEqualStrings("C:\\Windows\\System32\\cmd.exe /c \"echo a> made & echo b> ..\\made\"", said);
}
