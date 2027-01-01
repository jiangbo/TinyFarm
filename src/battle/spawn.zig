const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const config = @import("../config.zig");
const resource = @import("../resource.zig");

const World = ecs.World;

pub const DamagePopup = struct {
    anchor: zhu.Vector2,
    change: i32,
    elapsed: f32,

    pub fn duration(self: DamagePopup) f32 {
        return if (self.change > 0) 0.75 else 0.85;
    }
};

pub fn enter(world: *World, sceneWorld: *const World, enemy: ecs.Entity) config.Troop {
    const party = sceneWorld.getResourcePtr(resource.Party);
    for (party.activeMembers()) |id| _ = world.spawn(.{id});

    const troop = sceneWorld.get(enemy, component.map.Encounter).troop;
    const enemyId = troop.enemyId();
    for (0..troop.count()) |_| _ = world.spawn(.{enemyId});
    return troop;
}
