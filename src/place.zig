//! Where the ways past the walls are tried, and by what: a program of the tests' own.
const builtin = @import("builtin");
const std = @import("std");
const conduit = @import("conduit");
const root = @import("root.zig");
const given_file = @import("given.zig");

const io = std.testing.io;
const gpa = std.testing.allocator;

const breaker = if (builtin.target.os.tag == .windows) "breaker.exe" else "breaker";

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
            return if (ended == .exited) ended.exited else error.BrokeDown;
        }
        var child = try std.process.spawn(io, .{ .argv = try place.argv(way, what), .cwd = .{ .path = try place.at("given") }, .stdin = .ignore });
        const term = try child.wait(io);
        return if (term == .exited) term.exited else error.BrokeDown;
    }

    pub fn plan(place: *Place, way: []const u8, what: []const u8) !root.Plan {
        const folders = try place.arena.allocator().dupe(root.Folder, &.{
            .{ .path = try place.at("given"), .access = .write },
            .{ .path = try place.at("shown"), .access = .read },
        });
        return .{ .argv = try place.argv(way, what), .cwd = folders[0].path, .folders = folders, .accept = given_file.accepted };
    }

    pub fn inside(_: *Place, asked: root.Plan) !u32 {
        return endOf(try given_file.started(asked));
    }

    /// As `inside`, on Linux without namespaces.
    pub fn insideWithout(_: *Place, asked: root.Plan) !u32 {
        return endOf(try given_file.startedBy(asked, false));
    }

    fn endOf(started: root.Started) !u32 {
        var program = started;
        defer program.deinit(io);
        const term = try program.child.wait(io);
        return if (term == .exited) term.exited else error.BrokeDown;
    }
};
