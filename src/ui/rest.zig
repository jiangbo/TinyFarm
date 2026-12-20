const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");

const MenuEvent = enum(u8) { minus, plus, ok, cancel };

var hours: u8 = undefined;
var menu: zhu.extend.widget.Menu = @import("rest.zon");

pub fn init() void {
    menu.centerInWindow();
}

pub fn open() void {
    hours = 8;
}

pub fn update(world: *ecs.World) bool {
    switch (menu.updateEnum(MenuEvent, .{}) orelse return false) {
        .minus => hours -= 1,
        .plus => hours += 1,
        .ok => {
            world.addEvent(component.event.Rest{ .hours = hours });
            return true;
        },
        .cancel => return true,
    }
    hours = std.math.clamp(hours, 1, 24);
    return false;
}

pub fn draw() void {
    menu.draw();

    const position = menu.position.add(.xy(140, 82));
    zhu.text.drawI18nFmt(.@"rest.hours", .{ .hours = hours }, position, .{
        .anchor = .center,
        .shadow = .{ .color = .{ .a = 204 } },
    });
}
