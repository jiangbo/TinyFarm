const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("component.zig");
const config = @import("config.zig");
const resource = @import("resource.zig");

const actor = component.actor;
const Dialog = actor.Dialog;

pub fn interact(world: *const ecs.World, target: ecs.Entity) ?Dialog {
    const npc = world.get(target, ?actor.Npc) orelse return null;
    if (world.get(target, ?actor.Quest)) |id| {
        return questDialog(world, id, npc.name);
    }

    const josh = world.get(target, ?actor.Character) == .josh;
    var dialog: Dialog = .{ .lines = npc.dialog };
    if (josh and world.getResource(resource.Clock).isNight()) {
        dialog.lines = &.{.@"dialogue.merchant.night"};
    }
    if (dialog.lines.len == 0) return null;
    if (shop(world, target)) |id| dialog.popup = .{ .shop = id };
    return dialog;
}

fn questDialog(world: *const ecs.World, id: actor.Quest, name: ?zhu.i18n.Name) Dialog {
    const quest = config.Quest.get(id);
    const entry = world.getResource(resource.Quest).get(id);
    return switch (entry.status) {
        .available => .{
            .lines = quest.dialog.offer,
            .popup = .{ .quest = .{
                .id = id,
                .speaker = name orelse .@"quest_offer.speaker.default",
            } },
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
        .ready => .{ .lines = quest.dialog.ready },
        .completed => .{ .lines = quest.dialog.completed },
    };
}

fn shop(world: *const ecs.World, target: ecs.Entity) ?actor.Shop {
    const base = world.get(target, ?actor.Shop) orelse return null;
    if (base != .@"shop.village.general") return base;

    const clock = world.getResource(resource.Clock);
    if (clock.isNight()) return .@"shop.village.general.night";
    return .@"shop.village.general.day";
}
