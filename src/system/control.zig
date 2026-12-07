const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Inventory = @import("../resource/Inventory.zig");
const Map = @import("../resource/Map.zig");

const Actor = component.actor.Actor;
const Facing = component.actor.Facing;
const Player = component.actor.Player;
const Action = component.actor.Action;
const Busy = component.actor.Busy;
const WantUse = component.actor.WantUse;
const Position = component.Position;
const Target = component.ui.Target;
const Velocity = component.motion.Velocity;
const ItemEnum = component.item.ItemEnum;
const World = ecs.World;
const Entity = ecs.Entity;

const playerSpeed: f32 = 60;
const tileRange: i32 = 1;

pub fn update(world: *World) void {
    const player = world.getIdentity(Player).?;

    // 工具动作播放期间不接收新的移动和工具输入。
    if (world.has(player, Busy)) return;

    updateTargetAction(world, player);
    updateMovement(world, player);
}

fn updateMovement(world: *const World, player: Entity) void {
    if (world.has(player, Busy)) return;

    const velocity = world.getPtr(player, Velocity).?;
    const actor = world.getPtr(player, Actor).?;
    if (zhu.action.direction()) |dir| {
        velocity.value = dir.toVector().scale(playerSpeed);
        actor.action = .walk;
        actor.facing = zhu.enums.fromTag(Facing, dir);
    } else {
        velocity.value = .zero;
        actor.action = .idle;
    }
}

fn updateTargetAction(world: *World, player: Entity) void {
    const target = world.getPtr(player, Target).?;
    target.active = false;

    const inv = world.getResourcePtr(Inventory).?;
    const item = inv.active() orelse return;
    if (!isTargetItem(item)) return;

    const tool = zhu.action.pressed(.tool);
    const click = zhu.key.pressed(.MOUSE_LEFT);
    const pointer = !tool and (click or zhu.window.lastDevice == .mouse);

    const grid = world.getResourcePtr(Map).?.grid;
    const pos = world.get(player, Position).?;
    const actor = world.getPtr(player, Actor).?;
    var cell: zhu.extend.spatial.Cell = undefined;

    if (pointer) {
        const view = zhu.Rect.init(.zero, zhu.camera.size);
        if (zhu.mouse.captured or !view.contains(zhu.mouse.pos)) return;

        const here = grid.worldToCell(pos);
        cell = grid.worldToCell(zhu.camera.toWorld(zhu.mouse.pos));
        if (@abs(cell.x - here.x) > tileRange) return;
        if (@abs(cell.y - here.y) > tileRange) return;
    } else {
        var probe = pos;
        if (item == .axe or item == .pickaxe) {
            const shape = world.get(player, component.motion.Shape).?;
            probe = shape.offset(pos).toRect().center();
        }

        const half = grid.halfCell();
        switch (actor.facing) {
            .up => probe.y -= half.y,
            .down => probe.y += half.y,
            .left => probe.x -= half.x,
            .right => probe.x += half.x,
        }
        cell = grid.worldToCell(probe);
    }

    if (grid.cellToIndex(cell) == null) return;
    const position = grid.cellToWorld(cell);
    target.position = position;
    target.active = true;

    if (!tool and !click) return;
    if (pointer) {
        // 使用指针目标时，角色转向指针。
        const dir = zhu.camera.toWorld(zhu.mouse.pos).sub(pos);
        if (!dir.approxEqual(.zero)) {
            const facing = zhu.Direction.fromVector(dir).?;
            actor.facing = zhu.enums.fromTag(Facing, facing);
        }
    }

    actor.action = actionFromItem(item);
    world.getPtr(player, Velocity).?.value = .zero;
    world.add(player, WantUse{ .item = item, .target = position });
    world.add(player, Busy{});
}

fn isTargetItem(item: ItemEnum) bool {
    return switch (item) {
        .hoe, .water, .pickaxe, .axe, .sickle => true,
        .strawberry_seed, .potato_seed => true,
        .strawberry, .potato, .timber, .stone => false,
    };
}

fn actionFromItem(item: ItemEnum) Action {
    return switch (item) {
        .hoe => .hoe,
        .water => .watering,
        .pickaxe => .pickaxe,
        .axe => .axe,
        .sickle => .sickle,
        .strawberry_seed, .potato_seed => .planting,
        .strawberry, .potato, .timber, .stone => unreachable,
    };
}

fn testInventory(world: *World) *Inventory {
    if (world.getResourcePtr(Inventory)) |inv| return inv;
    world.addResource(Inventory{});
    return world.getResourcePtr(Inventory).?;
}

fn setActiveItem(world: *World, item: ItemEnum, count: u32) void {
    const inv = testInventory(world);
    inv.reset();
    _ = inv.add(item, count);
}

fn addTestPlayer(world: *World, position: zhu.Vector2) Entity {
    world.addResource(Map{
        .id = .school,
        .grid = .{ .width = 4, .height = 5, .cellSide = 16 },
    });
    const player = world.createIdentity(Player);
    world.add(player, position);
    world.add(player, Velocity{});
    world.add(player, Actor{});
    world.add(player, Target{});
    return player;
}

const testTarget = zhu.Vector2.xy(32, 48);

test "玩家同时输入两个方向时沿横轴移动" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    zhu.window.testing.setAction(.right, true);
    zhu.window.testing.setAction(.up, true);

    var world = World.init(std.testing.allocator);
    defer world.deinit();
    _ = testInventory(&world);

    const player = addTestPlayer(&world, .xy(24, 40));
    setActiveItem(&world, .strawberry, 1);

    update(&world);

    const velocity = world.get(player, Velocity).?;
    try std.testing.expectApproxEqAbs(playerSpeed, velocity.value.x, 0.01);
    try std.testing.expectEqual(@as(f32, 0), velocity.value.y);

    const actor = world.get(player, Actor).?;
    try std.testing.expectEqual(Action.walk, actor.action);
    try std.testing.expectEqual(Facing.right, actor.facing);
}

test "忙碌状态会跳过输入并保持动作" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    zhu.window.testing.setAction(.right, true);

    var world = World.init(std.testing.allocator);
    defer world.deinit();
    _ = testInventory(&world);

    const player = addTestPlayer(&world, .xy(24, 40));
    world.getPtr(player, Actor).?.action = .hoe;
    world.add(player, Busy{});

    update(&world);

    const velocity = world.get(player, Velocity).?;
    try std.testing.expect(velocity.value.approxEqual(.zero));
    const actor = world.get(player, Actor).?;
    try std.testing.expectEqual(Action.hoe, actor.action);
}

test "目标框只在工具或种子选中时显示" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();
    const device = zhu.window.lastDevice;
    defer zhu.window.lastDevice = device;
    zhu.window.lastDevice = .mouse;

    zhu.camera.init(.xy(640, 360));
    zhu.mouse.pos = .xy(32, 48);

    var world = World.init(std.testing.allocator);
    defer world.deinit();

    const player = addTestPlayer(&world, .xy(24, 40));
    setActiveItem(&world, .strawberry, 1);

    update(&world);
    try std.testing.expect(!world.get(player, Target).?.active);

    setActiveItem(&world, .hoe, 1);
    update(&world);
    try std.testing.expect(world.get(player, Target).?.active);

    zhu.mouse.pos = zhu.Vector2.inf.neg();
    update(&world);
    try std.testing.expect(!world.get(player, Target).?.active);
}

test "点击目标只写入使用意图" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    zhu.camera.init(.xy(640, 360));
    zhu.mouse.pos = testTarget;
    var world = World.init(std.testing.allocator);
    defer world.deinit();
    setActiveItem(&world, .hoe, 1);
    zhu.window.testing.setKey(.MOUSE_LEFT, true);

    const player = addTestPlayer(&world, .xy(24, 40));

    update(&world);

    try std.testing.expect(world.has(player, Busy));
    const actor = world.get(player, Actor).?;
    try std.testing.expectEqual(Action.hoe, actor.action);
    try std.testing.expect(world.get(player, Target).?.active);
    const want = world.get(player, WantUse).?;
    try std.testing.expectEqual(ItemEnum.hoe, want.item);
    try std.testing.expect(want.target.approxEqual(testTarget));
    const velocity = world.get(player, Velocity).?;
    try std.testing.expect(velocity.value.approxEqual(.zero));
}
