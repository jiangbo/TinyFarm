const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const resource = @import("../resource.zig");

const Actor = component.actor.Actor;
const Facing = component.actor.Facing;
const Player = component.actor.Player;
const Action = component.actor.Action;
const Busy = component.actor.Busy;
const WantUse = component.actor.WantUse;
const Position = component.Position;
const Target = component.ui.Target;
const Velocity = component.motion.Velocity;
const ItemId = component.item.Id;
const World = ecs.World;
const Entity = ecs.Entity;

const playerSpeed: f32 = 60;
const tileRange: i32 = 1;

pub fn update(world: *World) void {
    const player = world.current(Player).?;

    // 工具动作播放期间不接收新的移动和工具输入。
    if (world.has(player, Busy)) return;

    updateTargetAction(world, player);
    updateMovement(world, player);
}

fn updateMovement(world: *const World, player: Entity) void {
    if (world.has(player, Busy)) return;

    const velocity = world.getPtr(player, Velocity);
    const actor = world.getPtr(player, Actor);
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
    const target = world.getPtr(player, Target);
    target.active = false;

    const inv = world.getResourcePtr(resource.Inventory);
    const item = inv.active() orelse return;
    const action = actionFromItem(item) orelse return;

    const tool = zhu.action.pressed(.tool);
    const click = zhu.key.pressed(.MOUSE_LEFT);
    const pointer = !tool and (click or zhu.input.lastDevice == .mouse);

    const grid = world.getResourcePtr(resource.Map).grid;
    const pos = world.get(player, Position);
    const actor = world.getPtr(player, Actor);
    var cell: zhu.extend.spatial.Cell = undefined;

    if (pointer) {
        const view = zhu.camera.windowRect();
        if (zhu.mouse.blocked or !view.contains(zhu.mouse.pos)) return;

        const here = grid.worldToCell(pos);
        cell = grid.worldToCell(zhu.camera.main.toWorld(zhu.mouse.pos));
        if (@abs(cell.x - here.x) > tileRange) return;
        if (@abs(cell.y - here.y) > tileRange) return;
    } else {
        var probe = pos;
        if (item == .axe or item == .pickaxe) {
            const shape = world.get(player, component.motion.Shape);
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
        const dir = zhu.camera.main.toWorld(zhu.mouse.pos).sub(pos);
        if (!dir.approxEqual(.zero)) {
            const facing = zhu.Direction.fromVector(dir).?;
            actor.facing = zhu.enums.fromTag(Facing, facing);
        }
    }

    actor.action = action;
    world.getPtr(player, Velocity).value = .zero;
    world.add(player, WantUse{ .item = item, .target = position });
    world.add(player, Busy{});
}

fn actionFromItem(item: ItemId) ?Action {
    return switch (item) {
        .hoe => .hoe,
        .water => .watering,
        .pickaxe => .pickaxe,
        .axe => .axe,
        .sickle => .sickle,
        .strawberry_seed, .potato_seed => .planting,
        else => null,
    };
}
