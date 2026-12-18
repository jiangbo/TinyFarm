const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const save = @import("../save.zig");
const widget = zhu.extend.widget;
const Name = zhu.i18n.Name;

const menus: []const widget.Menu = @import("save.zon");

pub const Mode = enum { load, save };
pub const Request = enum { close, load };

var mode: Mode = .load;
var disabledBuffer: [menus[0].buttons.items.len]usize = undefined;
var disabled: std.ArrayList(usize) = .initBuffer(&disabledBuffer);
var menu: widget.Menu = menus[0];
var loadError: ?anyerror = null;

pub fn init() void {
    menu.centerInWindow();
    popup.popupMenu.centerInWindow();
}

pub fn open(next: Mode) void {
    mode = next;
    popup.slot = null;
    loadError = null;
    menu.title = menus[0].title;

    menu.buttons.disabled = &.{};
    if (mode == .load) openLoad();
    menu.reset();
}

pub fn update(world: *const ecs.World) ?Request {
    if (popup.slot != null) {
        if (popup.update()) |slot| write(world, slot);
        return null;
    }

    const event = menu.update(.{}) orelse return null;
    if (event == save.getSlots().len) return .close;
    const slot: u8 = @intCast(event);
    if (mode == .load) {
        save.readToCache(slot) catch |err| {
            loadError = err;
            menu.title = menus[0].title;
            return null;
        };
        return .load;
    }
    if (save.getSlots()[slot] == .empty) {
        write(world, slot);
        return null;
    }
    popup.slot = slot;
    return null;
}

fn write(world: *const ecs.World, slot: u8) void {
    loadError = null;
    if (save.write(world, slot)) {
        menu.title.text = .{ .name = .@"pause.message.saved" };
        menu.title.option.color = .rgb(64, 255, 64);
    } else {
        menu.title.text = .{ .name = .@"pause.message.save_failed" };
        menu.title.option.color = .rgb(255, 64, 64);
    }
}

pub fn draw() void {
    menu.draw();
    var buffer: [56]u8 = undefined;
    for (save.getSlots(), 0..) |slot, index| {
        const label = switch (slot) {
            .empty => zhu.i18n.get(.@"save_slot.status.empty"),
            .valid => |summary| slotLabel(&buffer, summary),
        };
        menu.drawLabel(index, label);
    }
    if (loadError) |err| {
        const key = Name.@"pause.message.load_failed_detail";
        const pos = menu.position.add(menu.title.position);
        const args = .{ .@"error" = @errorName(err) };
        zhu.text.drawI18n(key, args, pos, menu.title.option);
    }
    popup.draw();
}

fn slotLabel(buffer: []u8, summary: save.Summary) []const u8 {
    if (summary.timestamp <= 0) {
        const args = .{ .day = summary.day };
        return zhu.i18n.format(buffer, .@"save_slot.status.day", args);
    }

    const nanos = @as(i96, summary.timestamp) * std.time.ns_per_s;
    const date = zhu.localTime(.fromNanoseconds(nanos));
    var time: [16]u8 = undefined;
    const fmt = "{d:0>2}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}";
    const year = @abs(@mod(date.year, 100));
    const timestamp = zhu.format(&time, fmt, .{
        year,            @abs(date.month),  @abs(date.day),
        @abs(date.hour), @abs(date.minute),
    });
    const key = Name.@"save_slot.status.day_with_timestamp";
    const args = .{ .day = summary.day, .timestamp = timestamp };
    return zhu.i18n.format(buffer, key, args);
}

fn openLoad() void {
    disabled.clearRetainingCapacity();
    for (save.getSlots(), 0..) |slot, index| switch (slot) {
        .valid => {},
        .empty => disabled.appendAssumeCapacity(index),
    };
    menu.buttons.disabled = disabled.items;
}

const popup = struct {
    var slot: ?u8 = null;
    var popupMenu: widget.Menu = menus[1];

    fn update() ?u8 {
        const current = slot orelse return null;

        if (popupMenu.update(.{})) |event| {
            slot = null;
            if (event == 0) return current;
            if (event == 1) return null;
            unreachable;
        }
        return null;
    }

    fn draw() void {
        const current = slot orelse return;

        popupMenu.draw();
        const key = Name.@"save_slot.confirm.overwrite";
        const pos = popupMenu.position.add(popupMenu.title.position);
        const args = .{ .slot = current + 1 };
        zhu.text.drawI18n(key, args, pos, popupMenu.title.option);
    }
};
