const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");
const npc = @import("../npc.zig");

const World = ecs.World;
const Entity = ecs.Entity;
const Position = component.Position;
const Player = component.actor.Player;
const Actor = component.actor.Actor;
const Dialog = component.actor.Dialog;
const OpenPopup = component.event.OpenPopup;
const Interact = component.actor.Interact;
const Velocity = component.motion.Velocity;

pub fn update(world: *World) void {
    if (world.current(Dialog)) |target| {
        if (!inRange(world, target)) return close(world, target);
        if (zhu.action.pressed(.interact)) advanceDialog(world, target);
        return;
    }

    const target = world.current(Interact) orelse return;
    startDialog(world, target);
}

fn inRange(world: *World, target: Entity) bool {
    const playerPos = world.get(Player, Position);
    const targetPos = world.get(target, Position);
    return playerPos.sub(targetPos).length() <= Dialog.closeDist;
}

fn startDialog(world: *World, target: Entity) void {
    const dialog = npc.interact(world, target) orelse return;
    world.add(target, dialog);
    facePlayer(world, target);
    world.setCurrent(target, Dialog);
}

fn facePlayer(world: *const World, target: Entity) void {
    const playerPos = world.get(Player, Position);
    const targetPos = world.get(target, Position);

    // 对话开始时 NPC 停下，并面向玩家。
    if (world.getPtr(target, ?Velocity)) |velocity| {
        velocity.value = .zero;
    }
    const actor = world.getPtr(target, Actor);
    actor.action = .idle;

    const direction = playerPos.sub(targetPos);
    if (!direction.approxEqual(.zero)) {
        actor.facing = facingFromDirection(direction);
    }
}

fn facingFromDirection(direction: zhu.Vector2) component.actor.Facing {
    if (@abs(direction.x) > @abs(direction.y)) {
        return if (direction.x < 0) .left else .right;
    }
    return if (direction.y < 0) .up else .down;
}

fn advanceDialog(world: *World, target: Entity) void {
    const dialog = world.getPtr(target, Dialog);

    dialog.index += 1;
    if (dialog.index < dialog.lines.len) return;
    switch (dialog.onFinish) {
        .none => {},
        .shop => |id| world.addEvent(OpenPopup{ .shop = id }),
        .offer => |id| offerQuest(world, target, id),
        .turnIn => |id| turnIn(world, id),
        .recruit => |id| world.addEvent(OpenPopup{
            .recruit = .{ .actor = id, .target = target },
        }),
    }
    close(world, target);
}

fn offerQuest(world: *World, target: Entity, id: component.actor.Quest) void {
    const name = world.get(target, component.actor.Npc).name;
    const offer = OpenPopup.QuestOffer{
        .id = id,
        .speaker = name orelse .@"quest_offer.speaker.default",
    };
    world.addEvent(OpenPopup{ .quest = offer });
}

fn turnIn(world: *World, id: component.actor.Quest) void {
    const quests = world.getResourcePtr(resource.Quest);
    const inventory = world.getResourcePtr(resource.Inventory);
    const notice = world.getResourcePtr(resource.Notice).item();
    quests.complete(id, inventory) catch |err| {
        const key: zhu.i18n.Name = switch (err) {
            error.BagFull => .@"inventory.full",
            error.GoldOverflow => .@"shop.failure.gold_overflow",
            error.NotReady => unreachable,
        };
        return notice.show(zhu.i18n.get(key));
    };

    const reward = config.Quest.get(id).reward;
    notice.reset();
    if (reward.gold > 0) {
        notice.addLineI18n(.@"notice.gold_gained", .{ .amount = reward.gold });
    }
    for (reward.items) |stack| {
        const name = zhu.i18n.get(config.Item.get(stack.item).name);
        const args = .{ .item = name, .count = stack.count };
        notice.addLineI18n(.@"reward.item_gained", args);
    }
}

fn close(world: *World, target: Entity) void {
    world.remove(target, Dialog);
    world.add(target, Interact.Cooldown{ .timer = .init(0.35) });
    world.clearCurrent(Dialog);
}

fn addTestPlayer(world: *World, position: Position) Entity {
    const player = world.createCurrentEntity(Player);
    world.add(player, position);
    return player;
}

fn addTestNpc(world: *World, position: Position) Entity {
    const target = world.createEntity();
    world.add(target, position);
    world.add(target, Actor{});
    world.add(target, Velocity{ .value = .xy(1, 0) });
    const lines = &.{ .@"dialogue.greeter.hi", .@"dialogue.greeter.bye" };
    world.add(target, component.actor.Npc{ .dialog = lines });
    return target;
}

test "dialog 消费交互标记并开始对话" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();

    _ = addTestPlayer(&world, .xy(0, 0));
    const target = addTestNpc(&world, .xy(0, 10));
    world.setCurrent(target, Interact);

    update(&world);

    try std.testing.expectEqual(target, world.current(Dialog).?);
    try std.testing.expectEqual(target, world.current(Interact).?);
    try std.testing.expect(world.get(target, Velocity).value.approxEqual(.zero));
    try std.testing.expectEqual(.up, world.get(target, Actor).facing);
}

test "dialog 连续交互可以读完对话，结束后才进入冷却" {
    zhu.input.reset();
    defer zhu.input.reset();

    var world = World.init(std.testing.allocator);
    defer world.deinit();

    _ = addTestPlayer(&world, .xy(0, 0));
    const target = addTestNpc(&world, .xy(0, 10));
    world.setCurrent(target, Interact);
    update(&world);
    world.clearCurrent(Interact);

    zhu.window.testing.setAction(.interact, true);
    update(&world);
    try std.testing.expectEqual(@as(usize, 1), world.get(target, Dialog).index);
    try std.testing.expect(!world.has(target, Interact.Cooldown));

    zhu.window.testing.setAction(.interact, false);
    zhu.window.testing.setAction(.interact, true);
    update(&world);

    try std.testing.expectEqual(null, world.current(Dialog));
    try std.testing.expect(!world.has(target, Dialog));
    try std.testing.expect(world.has(target, Interact.Cooldown));
}

test "dialog 走远会关闭对话并开始冷却" {
    var world = World.init(std.testing.allocator);
    defer world.deinit();

    _ = addTestPlayer(&world, .xy(0, 0));
    const target = addTestNpc(&world, .xy(0, 128));
    startDialog(&world, target);

    update(&world);

    try std.testing.expectEqual(null, world.current(Dialog));
    try std.testing.expect(world.has(target, Interact.Cooldown));
}
