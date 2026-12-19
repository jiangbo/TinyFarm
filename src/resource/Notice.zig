const std = @import("std");
const zhu = @import("zhu");

timer: f32 = 0,
buffer: [1024]u8 = undefined,
len: usize = 0,

pub fn reset(self: *@This()) void {
    self.len = 0;
    self.timer = 0;
}

/// 复制提示文字，调用方可在返回后复用缓冲区。
pub fn show(self: *@This(), message: []const u8) void {
    self.reset();
    self.addLine(message);
}

pub fn showI18n(self: *@This(), name: zhu.i18n.Name, args: anytype) void {
    self.reset();
    self.addLineI18n(name, args);
}

/// 追加非空文本，已有内容时自动换行。
pub fn addLine(self: *@This(), line: []const u8) void {
    const buffer = self.lineBuffer();
    std.debug.assert(line.len <= buffer.len);
    @memcpy(buffer[0..line.len], line);
    self.finishLine(line.len);
}

pub fn addLineI18n(self: *@This(), name: zhu.i18n.Name, args: anytype) void {
    const line = zhu.i18n.format(self.lineBuffer(), name, args);
    self.finishLine(line.len);
}

fn lineBuffer(self: *@This()) []u8 {
    const rest = self.buffer[self.len..];
    if (self.len == 0 or rest.len == 0) return rest;
    return rest[1..];
}

fn finishLine(self: *@This(), size: usize) void {
    if (size == 0) return;
    if (self.len > 0) {
        self.buffer[self.len] = '\n';
        self.len += 1;
    }
    self.len += size;
    self.timer = 2;
}

pub fn text(self: *const @This()) []const u8 {
    return self.buffer[0..self.len];
}
