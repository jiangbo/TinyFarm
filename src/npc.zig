const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("config.zig");
const actor = @import("component.zig").actor;
const Clock = @import("resource.zig").Clock;

pub fn dialog(world: *const ecs.World, target: ecs.Entity) []const zhu.i18n.Name {
    if (world.get(target, ?actor.Quest)) |id| return config.Quest.get(id).dialog.offer;
    const npc = world.get(target, ?actor.Npc) orelse return &.{};
    if (world.get(target, ?actor.Character) != .josh) return npc.dialog;

    const clock = world.getResource(Clock);
    if (clock.isNight()) return &.{.@"dialogue.merchant.night"};
    return npc.dialog;
}

pub fn shop(world: *const ecs.World, target: ecs.Entity) ?actor.Shop {
    const base = world.get(target, ?actor.Shop) orelse return null;
    if (base != .@"shop.village.general") return base;

    const clock = world.getResource(Clock);
    if (clock.isNight()) return .@"shop.village.general.night";
    return .@"shop.village.general.day";
}
