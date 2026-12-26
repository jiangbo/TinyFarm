const std = @import("std");
const zhu = @import("zhu");

const scene = @import("scene.zig");

var commandBuffer: [32]zhu.batch.Command = undefined;
var soundBuffer: [20]zhu.audio.Sound = undefined;
var keyboardTime: f32 = 0;

fn init(allocator: std.mem.Allocator) void {
    if (@import("options").embedAssets) {
        zhu.assets.addPack(@embedFile("assets.pack")) catch |err|
            zhu.panic("invalid assets pack: {}", .{err});
    }
    zhu.camera.main.snap = true;
    zhu.batch.init(&commandBuffer, zhu.image(.@"custom/circle.png"));
    zhu.audio.init(&soundBuffer, .{ .sampleRate = 11025 });

    zhu.text.static.loadBitmap(zhu.path(.font), .{});

    if (!zhu.isWeb) zhu.window.useWindowIcon("icon.ico");
    initCursors();

    scene.init(allocator);
}

fn initCursors() void {
    // 箭头和食指对准尖端，张手和握拳分别按抓取位置校准。
    zhu.window.loadCursor(.CUSTOM_0, zhu.path(.cursor), .{
        .offset = .{ .x = 8, .y = 4 },
    });
    zhu.window.loadCursor(.CUSTOM_1, zhu.path(.cursorPointer), .{
        .offset = .{ .x = 12, .y = 2 },
    });
    zhu.window.loadCursor(.CUSTOM_2, zhu.path(.cursorGrab), .{
        .offset = .{ .x = 14, .y = 12 },
    });
    zhu.window.loadCursor(.CUSTOM_3, zhu.path(.cursorDragging), .{
        .offset = .{ .x = 18, .y = 12 },
    });

    zhu.mouse.styles = .init(.{
        .default = .CUSTOM_0,
        .pointer = .CUSTOM_1,
        .grab = .CUSTOM_2,
        .grabbing = .CUSTOM_3,
    });
}

fn frame(delta: f32) void {
    zhu.extend.debug.toggle(.X);

    const device = zhu.input.lastDevice;
    keyboardTime = if (device == .keyboard) keyboardTime + delta else 0;
    zhu.window.showCursor(switch (device) {
        .mouse => true,
        .keyboard => keyboardTime < 3,
        .touch, .gamepad => false,
    });
    if (!zhu.window.isCursorShown()) zhu.mouse.blockHover();
    scene.update(delta);

    scene.draw();
    if (zhu.extend.debug.enabled) drawDebug();
    zhu.batch.endDraw();
}

fn drawDebug() void {
    const stats = scene.world.stats();

    var entityBuffer: [32]u8 = undefined;
    var componentBuffer: [32]u8 = undefined;
    const entities = .{ stats.alive, stats.total };
    const rows = [_]zhu.extend.debug.Row{.{
        .label = "世界",
        .left = zhu.format(&entityBuffer, "实体 {}/{}", entities),
        .right = zhu.format(&componentBuffer, "组件 {}", .{stats.stores}),
    }};
    zhu.extend.debug.draw(.{ .extra = &rows });
}

fn deinit() void {
    scene.deinit();
}

const App = zhu.window.App(init, frame, deinit, .{
    .gamepad = true,
    .ime = true,
});

pub fn main(initInfo: std.process.Init) void {
    zhu.setup(initInfo, .{ .storage = "farm" });

    App.run("迷你农场", .xy(1280, 720), .{
        .logicSize = .xy(640, 360),
    });
}

test {
    std.testing.refAllDecls(scene);
}
