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

    const direction = readDirection();
    const velocity = direction.scale(playerSpeed);
    world.getPtr(player, Velocity).?.value = velocity;

    const actor = world.getPtr(player, Actor).?;
    if (direction.length2() == 0) {
        actor.action = Action.idle;
        return;
    }

    actor.action = Action.walk;
    actor.facing = facingFromDirection(direction);
}

fn readDirection() zhu.Vector2 {
    var direction: zhu.Vector2 = .zero;
    if (zhu.action.held(.left)) direction.x -= 1;
    if (zhu.action.held(.right)) direction.x += 1;
    if (zhu.action.held(.up)) direction.y -= 1;
    if (zhu.action.held(.down)) direction.y += 1;

    if (direction.length2() > 1) return direction.normalize();
    return direction;
}

fn targetPosition(world: *const World, player: Entity, item: ItemEnum) ?zhu.Vector2 {
    const grid = world.getResourcePtr(Map).?.grid;
    const pos = world.get(player, Position).?;
    var cell: zhu.extend.spatial.Cell = undefined;

    if (zhu.window.key.mayNotHave) {
        var probe = pos;
        if (item == .axe or item == .pickaxe) {
            const shape = world.get(player, component.motion.Shape).?;
            probe = shape.offset(pos).toRect().center();
        }

        const half = grid.halfCell();
        switch (world.get(player, Actor).?.facing) {
            .up => probe.y -= half.y,
            .down => probe.y += half.y,
            .left => probe.x -= half.x,
            .right => probe.x += half.x,
        }
        cell = grid.worldToCell(probe);
    } else {
        const view = zhu.Rect.init(.zero, zhu.camera.size);
        if (zhu.mouse.captured or !view.contains(zhu.mouse.pos)) return null;

        const here = grid.worldToCell(pos);
        cell = grid.worldToCell(zhu.camera.toWorld(zhu.mouse.pos));
        if (@abs(cell.x - here.x) > tileRange) return null;
        if (@abs(cell.y - here.y) > tileRange) return null;
    }

    if (grid.cellToIndex(cell) == null) return null;
    return grid.cellToWorld(cell);
}

fn updateTargetAction(world: *World, player: Entity) void {
    const target = world.getPtr(player, Target).?;
    target.active = false;

    const inv = world.getResourcePtr(Inventory).?;
    const item = inv.active() orelse return;
    if (!isTargetItem(item)) return;

    const position = targetPosition(world, player, item) orelse return;

    target.position = position;
    target.active = true;

    const touch = zhu.window.key.mayNotHave;
    const click = !touch and zhu.key.pressed(.MOUSE_LEFT);
    if (!click and !zhu.action.pressed(.tool)) return;

    const actor = world.getPtr(player, Actor).?;
    if (!touch) {
        // 鼠标点击会让角色面向点击位置。
        const pos = world.get(player, Position).?;
        const dir = zhu.camera.toWorld(zhu.mouse.pos).sub(pos);
        if (!dir.approxEqual(.zero)) actor.facing = facingFromDirection(dir);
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

fn facingFromDirection(direction: zhu.Vector2) Facing {
    if (@abs(direction.x) > @abs(direction.y)) {
        return if (direction.x < 0) .left else .right;
    }
    return if (direction.y < 0) .up else .down;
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

test "玩家控制会把方向键写入速度" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    zhu.window.testing.setKey(.D, true);
    zhu.window.testing.setKey(.W, true);

    var world = World.init(std.testing.allocator);
    defer world.deinit();
    _ = testInventory(&world);

    const player = addTestPlayer(&world, .xy(24, 40));
    setActiveItem(&world, .strawberry, 1);

    update(&world);

    const velocity = world.get(player, Velocity).?;
    try std.testing.expect(velocity.value.x > 0);
    try std.testing.expect(velocity.value.y < 0);
    const speed = velocity.value.length();
    try std.testing.expectApproxEqAbs(playerSpeed, speed, 0.01);

    const actor = world.get(player, Actor).?;
    try std.testing.expectEqual(Action.walk, actor.action);
    try std.testing.expectEqual(Facing.up, actor.facing);
}

test "忙碌状态会跳过输入并保持动作" {
    zhu.window.resetInput();
    defer zhu.window.resetInput();

    zhu.window.testing.setKey(.D, true);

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
