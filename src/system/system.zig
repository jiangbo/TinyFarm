const ecs = @import("ecs");

const animation = @import("animation.zig");
const chest = @import("chest.zig");
const control = @import("control.zig");
const dialog = @import("dialog.zig");
const farm = @import("farm.zig");
const interact = @import("interact.zig");
const life = @import("life.zig");
const light = @import("light.zig");
const movement = @import("movement.zig");
const pickup = @import("pickup.zig");
const sort = @import("sort.zig");
const sound = @import("sound.zig");
const time = @import("time.zig");
const transition = @import("transition.zig");
const wander = @import("wander.zig");

pub fn update(world: *ecs.World, delta: f32) void {
    // 时间先推进，地图跨天逻辑和灯光都依赖本帧最新时间事件。
    time.update(world, delta);

    // 控制系统先写入意图，移动系统统一结算位置和碰撞。
    control.update(world);
    light.update(world);
    life.update(world, delta);
    wander.update(world, delta);
    movement.update(world, delta);

    // 控制系统可能生成拾取物，所以拾取放在控制之后。
    pickup.update(world, delta);

    // 交互、相机跟随、动画和排序都读取本帧已结算的位置。
    interact.update(world, delta);
    dialog.update(world);
    chest.update(world);
    animation.update(world, delta);
    farm.update(world);
    sort.update(world);

    // 位置结算后生成切图请求。
    transition.update(world);

    // 音效最后播放，统一消费本帧前面系统发出的 SoundPlay 事件。
    sound.update(world);
}

/// 按正常更新顺序结算世界变化，不处理输入或推进自然时间。
pub fn sync(world: *ecs.World) void {
    time.update(world, 0);
    light.update(world);
    farm.update(world);
    sort.update(world);
}
