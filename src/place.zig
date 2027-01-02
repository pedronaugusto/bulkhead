//! Where the ways past the walls are tried, and by what: a program of the tests' own.
const builtin = @import("builtin");
const std = @import("std");
const conduit = @import("conduit");
const root = @import("root.zig");
const given_file = @import("given.zig");

const io = std.testing.io;
const gpa = std.testing.allocator;

const breaker = if (builtin.target.os.tag == .windows) "breaker.exe" else "breaker";

/// What the program ends with where it was asked for nothing it knows, or could not try.
const not_tried: u32 = if (builtin.target.os.tag == .windows) 65_535 else 255;

/// A folder given to write in, one given to read, and one that is not given, beside each other.
pub const Place = struct {
    top: given_file.Given,
    arena: std.heap.ArenaAllocator,

    pub fn make() !Place {
        var top = try given_file.Given.make();
        errdefer top.deinit();
        for ([_][]const u8{ "given", "shown", "outside" }) |name| try top.folder.dir.createDir(io, name, .default_dir);
        for ([_][]const u8{ "shown/file", "outside/file" }) |name| try top.folder.dir.writeFile(io, .{ .sub_path = name, .data = "kept" });
        try top.folder.dir.writeFile(io, .{ .sub_path = "given/" ++ breaker, .data = @embedFile("breaker"), .flags = .{ .permissions = .executable_file } });
        return .{ .top = top, .arena = .init(gpa) };
    }

    pub fn deinit(place: *Place) void {
        place.arena.deinit();
        place.top.deinit();
    }

    pub fn text(place: *Place, comptime format: []const u8, args: anytype) ![:0]const u8 {
        return place.arena.allocator().printSentinel(format, args, 0);
    }

    /// The whole path of `name`.
    pub fn at(place: *Place, name: []const u8) ![:0]const u8 {
        return place.text("{s}/{s}", .{ place.top.path, name });
    }

    /// A local socket in one of the folders: an address holds about a hundred bytes of a name, and
    /// the whole path may be longer. Every program tried here starts in `given`.
    pub const Socket = struct {
        /// For this process.
        here: [:0]const u8,
        /// For a program tried here.
        tried: [:0]const u8,
    };

    /// The socket `name` in the folder `folder`.
    pub fn socket(place: *Place, folder: []const u8, name: []const u8) !Socket {
        return .{
            .here = try place.text(".zig-cache/tmp/{s}/{s}/{s}", .{ &place.top.folder.sub_path, folder, name }),
            .tried = try place.text("../{s}/{s}", .{ folder, name }),
        };
    }

    pub fn argv(place: *Place, way: []const u8, what: []const u8) ![]const []const u8 {
        return place.arena.allocator().dupe([]const u8, &.{ try place.at("given/" ++ breaker), way, what });
    }

    pub fn outside(place: *Place, way: []const u8, what: []const u8) !u32 {
        if (builtin.target.os.tag == .windows) {
            // std's keeps the lowest byte of a status alone.
            var whole = try conduit.Child.spawn(gpa, io, .{ .argv = try place.argv(way, what), .cwd = try place.at("given"), .stdio = .ignore });
            defer whole.deinit(io);
            const ended = try whole.wait(io);
            return if (ended == .exited) answerOf(ended.exited, "outside", &.{ way, what }) else error.BrokeDown;
        }
        var child = try std.process.spawn(io, .{ .argv = try place.argv(way, what), .cwd = .{ .path = try place.at("given") }, .stdin = .ignore });
        const term = try child.wait(io);
        return if (term == .exited) answerOf(term.exited, "outside", &.{ way, what }) else error.BrokeDown;
    }

    pub fn plan(place: *Place, way: []const u8, what: []const u8) !root.Plan {
        const folders = try place.arena.allocator().dupe(root.Folder, &.{
            .{ .path = try place.at("given"), .access = .write },
            .{ .path = try place.at("shown"), .access = .read },
        });
        return .{ .argv = try place.argv(way, what), .cwd = folders[0].path, .folders = folders, .accept = given_file.accepted };
    }

    pub fn inside(_: *Place, asked: root.Plan) !u32 {
        return endOf(try given_file.started(asked), asked);
    }

    /// As `inside`, on Linux without namespaces.
    pub fn insideWithout(_: *Place, asked: root.Plan) !u32 {
        return endOf(try given_file.startedBy(asked, false), asked);
    }

    fn endOf(started: root.Started, asked: root.Plan) !u32 {
        var program = started;
        defer program.deinit(io);
        const term = try program.child.wait(io);
        return if (term == .exited) answerOf(term.exited, "inside", asked.argv[1..]) else error.BrokeDown;
    }

    /// `status`, where it is an answer. What was not tried has none, and fails by that name whatever
    /// was wanted of it.
    fn answerOf(status: u32, where: []const u8, asked: []const []const u8) error{NotTried}!u32 {
        if (status != not_tried) return status;
        std.debug.print("not tried {s}:", .{where});
        for (asked) |each| std.debug.print(" {s}", .{each});
        std.debug.print("\n", .{});
        return error.NotTried;
    }
};

/// What `way` ended with, null where it was not tried: one of many, that is not to keep the rest from
/// being tried. It is equal to no answer.
pub fn orNotTried(way: anyerror!u32) !?u32 {
    return way catch |err| if (err == error.NotTried) null else err;
}
