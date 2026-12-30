const ecs = @import("ecs");

const component = @import("component.zig");
const config = @import("config.zig");
const resource = @import("resource.zig");

const actor = component.actor;
const Dialog = actor.Dialog;

pub fn interact(world: *const ecs.World, target: ecs.Entity) ?Dialog {
    const npc = world.get(target, ?actor.Npc) orelse return null;
    if (world.get(target, ?actor.Quest)) |id| return questDialog(world, id);

    var dialog: Dialog = .{ .lines = npc.dialog };
    if (world.get(target, ?actor.Shop)) |id| {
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
    if (world.get(target, ?actor.Recruit)) |id| {
        if (!world.getResourcePtr(resource.Party).isRecruited(id)) {
            dialog.onFinish = .{ .recruit = id };
        }
    }
    if (dialog.lines.len == 0) return null;
    return dialog;
}

fn questDialog(world: *const ecs.World, id: actor.Quest) Dialog {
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

fn selectShop(world: *const ecs.World, base: actor.Shop) actor.Shop {
    if (base != .@"shop.village.general") return base;

    const quests = world.getResourcePtr(resource.Quest);
    if (quests.status(.@"quest.village.goblin_cleanup") == .completed) {
        return .@"shop.village.general.post_slime_cleanup";
    }
    const clock = world.getResource(resource.Clock);
    if (clock.isNight()) return .@"shop.village.general.night";
    return .@"shop.village.general.day";
}
