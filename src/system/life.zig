const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Clock = @import("../resource.zig").Clock;

const Actor = component.actor.Actor;
const Life = component.actor.Life;
const Velocity = component.motion.Velocity;
const Wander = component.actor.Wander;

pub fn update(world: *const ecs.World, delta: f32) void {
    const clock = world.getResource(Clock);
    if (clock.period == .deepNight) {
        return updateSleep(world);
    }

    updateDay(world, delta);
}

fn updateSleep(world: *const ecs.World) void {
    var query = world.query(.{ Actor, Life, ?Velocity, ?Wander });
    while (query.next()) |row| {
        const actor = row.getPtr(Actor);
        const life = row.getPtr(Life);

        // 深夜睡觉优先于进食，直接停住并跳过后续生活逻辑。
        life.state = .sleep;
        life.timer = 0;
        faceFront(actor);
        actor.action = .sleep;
        stopMoving(row.getPtr(?Velocity), row.getPtr(?Wander));
    }
}

fn updateDay(world: *const ecs.World, delta: f32) void {
    var query = world.query(.{ Actor, Life, ?Velocity, ?Wander });
    while (query.next()) |row| {
        const actor = row.getPtr(Actor);
        const life = row.getPtr(Life);

        // 离开深夜后恢复普通状态，并重新安排下一次进食。
        if (life.state == .sleep) {
            enterNormal(life);
            actor.action = .idle;
        }

        switch (life.state) {
            .normal => {
                // 普通状态下等待进食冷却结束。
                life.timer -= delta;
                if (life.timer > 0) continue;

                // 冷却结束后进入进食，进食时长也做轻微随机。
                life.state = .eat;
                const duration = Life.eatDuration;
                life.timer = zhu.random.float(duration * 0.5, duration);
                faceFront(actor);
                actor.action = .eat;
                stopMoving(row.getPtr(?Velocity), row.getPtr(?Wander));
            },
            .eat => {
                // 进食期间持续保持动作并停止移动。
                life.timer -= delta;
                faceFront(actor);
                actor.action = .eat;
                stopMoving(row.getPtr(?Velocity), row.getPtr(?Wander));
                if (life.timer > 0) continue;

                // 进食结束后回到普通状态，等待下一次进食。
                enterNormal(life);
                actor.action = .idle;
            },
            .sleep => unreachable,
        }
    }
}

fn faceFront(actor: *Actor) void {
    // 动物睡觉和进食没有背面帧，朝上时使用正面帧替代。
    if (actor.facing == .up) actor.facing = .down;
}

fn enterNormal(life: *Life) void {
    life.state = .normal;
    const interval = Life.eatInterval;
    // 下一次进食等待时间随机化，避免多个角色节奏完全同步。
    life.timer = zhu.random.float(interval * 0.5, interval);
}

fn stopMoving(velocity: ?*Velocity, wander: ?*Wander) void {
    if (velocity) |v| v.value = .zero;
    if (wander) |w| {
        w.moving = false;
        w.waitTimer = 0;
        w.stuckTimer = 0;
    }
}
