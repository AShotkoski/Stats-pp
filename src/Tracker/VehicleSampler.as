// Keeps last frame's vehicle sample and the last sample taken right before a teleport
// (respawn / reset), since MLFeed reports those after the car has already moved.
class VehicleSampler {
    bool prevValid = false;
    vec3 prevPos;
    float prevSpeed = 0;        // km/h, |WorldVel|
    float prevFront = 0;        // km/h, FrontSpeed
    uint64 prevAt = 0;

    bool tpValid = false;
    vec3 tpPos;
    float tpSpeed = 0;
    uint64 tpAt = 0;

    float lastNonZeroSpeed = 0;
    float lastNonZeroFront = 0;
    float lastMove = 0;         // metres moved since the previous frame; 0 on teleports and gaps
    bool teleported = false;    // a teleport or gap was detected this frame

    // Output of Pick()
    bool pickValid = false;
    vec3 pickPos;
    float pickSpeed = 0;

    void Reset() {
        prevValid = false;
        tpValid = false;
        pickValid = false;
        lastMove = 0;
        teleported = false;
        lastNonZeroSpeed = 0;
        lastNonZeroFront = 0;
    }

    void Sample(uint64 now) {
        auto vis = VehicleState::ViewingPlayerState();
        lastMove = 0;
        teleported = false;
        if (vis is null) {
            if (prevValid) MarkTeleport(now);
            prevValid = false;
            return;
        }
        vec3 pos = vis.Position;
        float speed = vis.WorldVel.Length() * 3.6f;
        float front = vis.FrontSpeed * 3.6f;
        if (prevValid) {
            float dt = float(now - prevAt) * 0.001f;
            float maxMove = (prevSpeed / 3.6f) * dt * 3.0f + 2.0f;
            float moved = Math::Distance(pos, prevPos);
            if (moved > maxMove) MarkTeleport(now);
            else lastMove = moved;
        }
        prevValid = true;
        prevPos = pos;
        prevSpeed = speed;
        prevFront = front;
        prevAt = now;
        if (speed != 0) lastNonZeroSpeed = speed;
        if (front != 0) lastNonZeroFront = front;
    }

    void MarkTeleport(uint64 now) {
        teleported = true;
        tpValid = true;
        tpPos = prevPos;
        tpSpeed = prevSpeed;
        tpAt = now;
    }

    // Position/speed to attribute to a respawn, reset or leave.
    void Pick(uint64 now) {
        if (tpValid && now - tpAt < 1000) {
            pickValid = true;
            pickPos = tpPos;
            pickSpeed = tpSpeed;
        } else if (prevValid) {
            pickValid = true;
            pickPos = prevPos;
            pickSpeed = prevSpeed;
        } else {
            pickValid = false;
        }
    }

    // Speeds at a CP, with Split Speeds' fix for a speed reading exactly 0.
    float CpSpeed() { return (prevValid && prevSpeed != 0) ? prevSpeed : lastNonZeroSpeed; }
    float CpFront() { return (prevValid && prevFront != 0) ? prevFront : lastNonZeroFront; }
}
