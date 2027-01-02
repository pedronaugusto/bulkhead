//! What this machine can hold of what a plan asks, and what came of it.
const std = @import("std");
const plan_file = @import("plan.zig");
const promise_file = @import("promise.zig");

const Answer = promise_file.Answer;
const Promise = promise_file.Promise;

/// What this machine holds of a plan, promise by promise, and what the system refused.
pub const Report = struct {
    /// The answer to each promise the plan asks for, null for one it does not.
    answers: std.EnumArray(Promise, ?Answer) = .initFill(null),
    /// The step the system refused, in the trial or, with `error.SetupFailed`, in the start after it.
    failed: ?Step = null,
    /// The step of the control group that was refused, where a limit is `group_refused`. Where
    /// systemd-run gave none its number is what that ended with, or 0 where it did not start.
    group: ?Step = null,
    /// The step of the namespaces that was refused, where the walls stand without them and `files` is
    /// held but for what that leaves open.
    namespaces: ?Step = null,
    /// Whether it could not be shown that all that was started for the set-up has ended, after the
    /// step in `failed` or once the walls were proven. None of it is the caller's program.
    not_shown: bool = false,

    /// A step of setting the walls up that the system refused.
    pub const Step = struct {
        /// Private: what was being set up, ended by zeros.
        text: [112]u8 = @splat(0),
        /// The system's own number for why not.
        code: u32,

        /// The step called `step`, refused with the system's number `code`.
        pub fn of(step: []const u8, code: u32) Step {
            var made: Step = .{ .code = code };
            const length = @min(step.len, made.text.len);
            @memcpy(made.text[0..length], step[0..length]);
            return made;
        }

        /// What was being set up.
        pub fn name(step: *const Step) []const u8 {
            return std.mem.sliceTo(&step.text, 0);
        }
    };

    /// How far `promise` is held, null where the plan does not ask for it.
    pub fn answer(report: *const Report, promise: Promise) ?Answer {
        return report.answers.get(promise);
    }

    /// The first promise that is held less than `plan` accepts, null where the program may start.
    /// One that is asked for and has no answer is not held.
    pub fn refused(report: *const Report, plan: plan_file.Plan) ?Promise {
        var asked = plan.asked().iterator();
        while (asked.next()) |promise| {
            const given = report.answers.get(promise) orelse return promise;
            const held = switch (given) {
                .enforced => true,
                .unavailable => false,
                .sampled => for (plan.accept) |accepted| {
                    if (accepted == .sampled and accepted.sampled == promise) break true;
                } else false,
                .partial => |gaps| open: {
                    var left = gaps;
                    for (plan.accept) |accepted| if (accepted == .partial) left.remove(accepted.partial);
                    break :open left.count() == 0;
                },
            };
            if (!held) return promise;
        }
        return null;
    }

    /// Writes a line for each promise asked for.
    pub fn format(report: Report, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (std.enums.values(Promise)) |promise| {
            const given = report.answers.get(promise) orelse continue;
            try writer.print("{t}: {f}\n", .{ promise, given });
        }
        for ([_]?Step{ report.failed, report.group }) |refusal| if (refusal) |step| try writer.print("the system refused {s}: {d}\n", .{ step.name(), step.code });
        if (report.namespaces) |step| try writer.print("the walls stand without namespaces, as the system refused {s}: {d}; on Ubuntu an administrator can allow them to an installed helper, by an AppArmor profile with `userns`\n", .{ step.name(), step.code });
        if (report.not_shown) try writer.writeAll("it was not shown that all started for the set-up has ended\n");
    }
};
