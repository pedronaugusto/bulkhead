//! What the tries past the walls say of themselves.
const std = @import("std");
const place_file = @import("place.zig");

test "what was not tried is no answer, outside and inside" {
    var place = try place_file.Place.make();
    defer place.deinit();
    try std.testing.expectError(error.NotTried, place.outside("no such way", ""));
    try std.testing.expectEqual(null, try place_file.orNotTried(place.outside("no such way", "")));
    try std.testing.expectEqual(0, try place_file.orNotTried(place.outside("read", try place.at("shown/file"))));
    // Last, and with the skip of a machine that makes no walls let through: the rest is tried on each.
    if (place.inside(try place.plan("no such way", ""))) |_| return error.TestUnexpectedResult else |err| if (err != error.NotTried) return err;
}
