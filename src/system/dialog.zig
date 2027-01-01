const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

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
    const dialog = createDialog(world, target) orelse return;
    world.add(target, dialog);
    facePlayer(world, target);
    world.setCurrent(target, Dialog);
}

fn createDialog(world: *const World, target: Entity) ?Dialog {
    const npc = world.get(target, ?component.actor.Npc) orelse return null;
    if (world.get(target, ?component.actor.Quest)) |id| return questDialog(world, id);

    var dialog: Dialog = .{ .lines = npc.dialog };
    if (world.get(target, ?component.actor.Shop)) |id| {
        const shop = selectShop(world, id);
        dialog.onFinish = .{ .shop = shop };
        dialog.lines = switch (shop) {
            .@"shop.village.general.night" => &.{.@"dialogue.merchant.night"},
            .@"shop.village.general.post_slime_cleanup" => &.{
                .@"dialogue.merchant.post_quest",
            },
            else => npc.dialog,
        };
    }
    if (world.get(target, ?component.actor.Recruit)) |id| {
        if (!world.getResourcePtr(resource.Party).isRecruited(id)) {
            dialog.onFinish = .{ .recruit = id };
        }
    }
    if (dialog.lines.len == 0) return null;
    return dialog;
}

fn questDialog(world: *const World, id: component.actor.Quest) Dialog {
    const quest = config.Quest.get(id);
    const entry = world.getResourcePtr(resource.Quest).get(id);
    return switch (entry.status) {
        .available => .{
            .lines = quest.dialog.offer,
            .onFinish = .{ .offer = id },
        },
        .active => .{
            .lines = quest.dialog.inProgress,
            .progress = .{
                .current = entry.progress,
                .required = switch (quest.objective) {
                    .defeat => |target| target.count,
                },
            },
        },
        .ready => .{
            .lines = quest.dialog.ready,
            .onFinish = .{ .turnIn = id },
        },
        .completed => .{ .lines = quest.dialog.completed },
    };
}

fn selectShop(world: *const World, base: component.actor.Shop) component.actor.Shop {
    if (base != .@"shop.village.general") return base;

    const quests = world.getResourcePtr(resource.Quest);
    if (quests.status(.@"quest.village.goblin_cleanup") == .completed) {
        return .@"shop.village.general.post_slime_cleanup";
    }
    const clock = world.getResource(resource.Clock);
    if (clock.isNight()) return .@"shop.village.general.night";
    return .@"shop.village.general.day";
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
