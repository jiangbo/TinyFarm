const component = @import("../component.zig");

pub const Period = component.time.Period;

day: u32 = 1,
hour: u8 = 6,
minute: f32 = 0.0,
period: Period = .dawn,

pub fn reset(self: *@This()) void {
    self.* = .{};
}

pub fn hourOfDay(self: *const @This()) f32 {
    return @as(f32, @floatFromInt(self.hour)) + self.minute / 60;
}

/// 昼夜二分，18:00 至次日 06:00 为夜间。
pub fn isNight(self: *const @This()) bool {
    return self.hour >= 18 or self.hour < 6;
}
