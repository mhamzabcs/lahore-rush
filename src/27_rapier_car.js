/* =========================================================
   RAPIER CAR PHYSICS — the player's roadster is a real rigid body
   ---------------------------------------------------------
   Rapier (WASM, embedded in the bundle) runs the chassis + 4-wheel
   ray-cast vehicle controller: sprung suspension, tyre grip, engine
   force, braking, weight transfer, jumps and collisions.
   Traffic, AI rivals and pedestrians stay on the game's road-coordinate
   logic and push this body through impulses (see collideWith).
   A thin stability layer on top keeps the arcade handling of the old
   custom model: grip-limited steering target, handbrake drift, anti-roll.
   ========================================================= */
const CAR_MASS = 1400; // kg — also used by the game-level impact model

const CarPhysics = (() => {
  const CFG = {
    G: 17.0, MASS: CAR_MASS,
    // chassis reference: body origin is the centre of mass, REST_H above the road at rest
    REST_H: 0.5115, CONN_Y: 0.02, REST_LEN: 0.34, WHEEL_R: 0.31, MAX_TRAVEL: 0.18,
    STIFF: 34, COMP: 4.2, RELAX: 2.6, MAX_SUSP_FORCE: 60000,
    FRIC_F: 3.2, FRIC_R: 3.2, FRIC_HB: 1.2, SIDE_STIFF: 1.0,
    HW: 0.86, HH: 0.27, HL: 2.05, COL_Y: 0.14, DENSITY: 0,
    TRACK: 0.91, FRONT_Z: 1.28, REAR_Z: -1.22, WHEELBASE: 2.50, // Countach v2 axles
    // powertrain (mirrors the old arcade curves so pace/top speed stay familiar)
    A_NORM: 14.5, A_BOOST: 23.0, VMAX: 46.5, VMAX_BOOST: 57.0,
    BRAKE: 150, HB_BRAKE: 4.0, REVERSE_ACC: 11.0, REVERSE_VMAX: 8.5,
    // 6-speed gearbox: upshift speed (km/h) per gear, per-gear pull, and shift feel
    GEAR_TOPS: [30, 56, 85, 117, 153, 240],
    GEAR_PULL: [1.30, 1.24, 1.18, 1.13, 1.08, 1.0],
    GEAR_DOWN: 0.82,                 // downshift when speed falls below 82% of the previous gear's top
    SHIFT_UP_T: 0.20, SHIFT_DOWN_T: 0.08, // base upshift cut; early gears shift a little quicker
    SHIFT_DRAG: 1.2,                 // m/s² clutch/engine braking while the drive is cut for a shift
    SHIFT_SURGE: 0.14, SHIFT_SURGE_T: 0.34, // smooth torque swell after the new gear bites (sin²-like envelope)
    SHIFT_KICK_UP: 480, SHIFT_KICK_DOWN: 140, // pitch torque impulse (N·m·s) at engagement; upshift kick scales with gear
    // driver aids / feel
    K_YAW: 40, K_YAW_HB: 28, K_YAW_AIR: 2.0, K_YAW_KICK_DECAY: 3.5, KICK_MAX: 2.2, STEER_RATE: 12,
    K_AIR_ATT: 1.8, K_GROUND_ATT: 1.5, GRIP_USE: 1.0, YAW_HB_MUL: 1.45,
    YAW_CAP: 2.6, YAW_CAP_HB: 2.6,
    STEER_MAX: 0.55,                 // full lock (rad): ~9 m turning circle when crawling
    YAW_LOW: 1.1,                    // rad/s held from ~18 km/h until CURVE_FAST takes over at ~68 km/h
    CURVE_FAST: 0.058,               // turn curvature (1/m) at speed
    SUBSTEP: 1 / 110, // physics runs at >=110 Hz, independent of display refresh
  };
  CFG.DENSITY = CAR_MASS / ((2 * CFG.HW) * (2 * CFG.HH) * (2 * CFG.HL)); // collider volume → 1400 kg

  let world = null, chassis = null, vehicle = null, ready = false, hasStepped = false;
  let steerAngle = 0, disturbT = 0, spinKick = 0;
  let gear = 1, shiftT = 0, shiftTotal = 0, shiftDir = 0, surgeT = 0;
  // per-wheel rest suspension length (so the visual wheels sit at wheelR at rest)
  const REST_SUSP = CFG.REST_H + CFG.CONN_Y - CFG.WHEEL_R;

  const S = {
    x: 0, y: CFG.REST_H, z: 0, qx: 0, qy: 0, qz: 0, qw: 1,
    vx: 0, vy: 0, vz: 0, avx: 0, avy: 0, avz: 0,
    heading: 0, vF: 0, vL: 0, yawRate: 0, visualY: 0, speed: 0,
    contacts: 4, susp: [REST_SUSP, REST_SUSP, REST_SUSP, REST_SUSP],
    steer: [0, 0, 0, 0], wheelRot: [0, 0, 0, 0], onGround: [true, true, true, true],
    // gearbox state + one-frame event flags (shiftStart / shiftEngage: +1 up, -1 down, 0 none)
    gear: 1, rpm: 0.18, shifting: false, shiftDir: 0, shiftT: 0, shiftTotal: 0, surge: 0,
    shiftStart: 0, shiftEngage: 0, shiftGear: 1,
  };

  function calcRpm(g, vF) {
    const kmh = Math.abs(vF) * 3.6;
    if (g <= 0) return clamp(0.2 + 0.8 * kmh / 30, 0, 1);
    const lo = g <= 1 ? 0 : CFG.GEAR_TOPS[g - 2];
    const hi = CFG.GEAR_TOPS[g - 1];
    const t = clamp((kmh - lo) / Math.max(1, hi - lo), 0, 1);
    return clamp(0.18 + 0.82 * t, 0, 1);
  }

  // wheel order matches playerCar.wheels in 25_roadster.js: [front +x, front -x, rear +x, rear -x]
  const WHEELS = [
    { x: CFG.TRACK, z: CFG.FRONT_Z, front: true },
    { x: -CFG.TRACK, z: CFG.FRONT_Z, front: true },
    { x: CFG.TRACK, z: CFG.REAR_Z, front: false },
    { x: -CFG.TRACK, z: CFG.REAR_Z, front: false },
  ];

  function init() {
    if (ready) return;
    const R = RAPIER;
    if (!R) throw new Error('Rapier bundle is not loaded');
    world = new R.World({ x: 0, y: -CFG.G, z: 0 });
    world.timestep = 1 / 60;
    // the whole boulevard is flat: one big fixed ground slab, top face at y = 0
    world.createCollider(R.ColliderDesc.cuboid(4000, 0.5, 4000).setTranslation(0, -0.5, 0).setFriction(1.0).setRestitution(0));

    chassis = world.createRigidBody(
      R.RigidBodyDesc.dynamic()
        .setTranslation(0, CFG.REST_H, 0)
        .setLinearDamping(0)
        .setAngularDamping(0.6)
        .setCanSleep(false)
        .setCcdEnabled(true)
    );
    world.createCollider(
      R.ColliderDesc.cuboid(CFG.HW, CFG.HH, CFG.HL)
        .setTranslation(0, CFG.COL_Y, 0)
        .setDensity(CFG.DENSITY)
        .setFriction(0.6)
        .setRestitution(0.0),
      chassis
    );

    vehicle = world.createVehicleController(chassis);
    vehicle.indexUpAxis = 1;
    vehicle.setIndexForwardAxis = 2; // chassis forward = +Z
    for (const w of WHEELS) {
      vehicle.addWheel(
        { x: w.x, y: CFG.CONN_Y, z: w.z },
        { x: 0, y: -1, z: 0 },   // suspension ray straight down
        { x: -1, y: 0, z: 0 },   // axle along -X
        CFG.REST_LEN, CFG.WHEEL_R
      );
    }
    for (let i = 0; i < 4; i++) {
      vehicle.setWheelSuspensionStiffness(i, CFG.STIFF);
      vehicle.setWheelSuspensionCompression(i, CFG.COMP);
      vehicle.setWheelSuspensionRelaxation(i, CFG.RELAX);
      vehicle.setWheelMaxSuspensionTravel(i, CFG.MAX_TRAVEL);
      vehicle.setWheelMaxSuspensionForce(i, CFG.MAX_SUSP_FORCE);
      vehicle.setWheelSideFrictionStiffness(i, CFG.SIDE_STIFF);
    }
    ready = true;
    reset(0, 0, 0);
  }

  function read() {
    if (!ready || !hasStepped) return S; // before the first step keep the clean reset snapshot
    const t = chassis.translation(), v = chassis.linvel(), r = chassis.rotation(), av = chassis.angvel();
    S.x = t.x; S.y = t.y; S.z = t.z;
    S.qx = r.x; S.qy = r.y; S.qz = r.z; S.qw = r.w;
    S.vx = v.x; S.vy = v.y; S.vz = v.z;
    S.avx = av.x; S.avy = av.y; S.avz = av.z;
    // forward = q * (0,0,1)
    const fx = 2 * (r.x * r.z + r.w * r.y), fz = 1 - 2 * (r.x * r.x + r.y * r.y);
    S.heading = Math.atan2(fx, fz);
    const hx = Math.sin(S.heading), hz = Math.cos(S.heading);
    S.vF = v.x * hx + v.z * hz;
    S.vL = v.x * hz - v.z * hx;
    S.speed = Math.hypot(v.x, v.z);
    S.yawRate = av.y;
    S.gear = gear; S.rpm = calcRpm(gear, S.vF);
    S.shifting = shiftT > 0; S.shiftDir = shiftDir; S.shiftT = shiftT; S.shiftTotal = shiftTotal;
    S.surge = surgeT > 0 ? surgeT / CFG.SHIFT_SURGE_T : 0;
    // visual origin (road-contact centre) = body centre − R * (0, REST_H, 0)
    const offX = 2 * (r.x * r.y - r.w * r.z) * CFG.REST_H;
    const offY = (1 - 2 * (r.x * r.x + r.z * r.z)) * CFG.REST_H;
    const offZ = 2 * (r.y * r.z + r.w * r.x) * CFG.REST_H;
    S.visualY = t.y - offY;
    S._visX = t.x - offX;
    S._visZ = t.z - offZ;
    let c = 0;
    for (let i = 0; i < 4; i++) {
      const contact = vehicle.wheelIsInContact(i);
      S.onGround[i] = contact;
      if (contact) c++;
      const sl = vehicle.wheelSuspensionLength(i);
      S.susp[i] = sl == null ? CFG.REST_LEN : sl;
      const st = vehicle.wheelSteering(i);
      S.steer[i] = st == null ? 0 : st;
      const wr = vehicle.wheelRotation(i);
      S.wheelRot[i] = wr == null ? 0 : wr;
    }
    S.contacts = c;
    return S;
  }

  function reset(x, z, heading) {
    if (!ready) return;
    const s = Math.sin(heading * 0.5), c = Math.cos(heading * 0.5);
    chassis.setTranslation({ x, y: CFG.REST_H, z }, true);
    chassis.setRotation({ x: 0, y: s, z: 0, w: c }, true);
    chassis.setLinvel({ x: 0, y: 0, z: 0 }, true);
    chassis.setAngvel({ x: 0, y: 0, z: 0 }, true);
    for (let i = 0; i < 4; i++) {
      vehicle.setWheelEngineForce(i, 0);
      vehicle.setWheelBrake(i, 0);
      vehicle.setWheelSteering(i, 0);
      vehicle.setWheelFrictionSlip(i, i < 2 ? CFG.FRIC_F : CFG.FRIC_R);
    }
    steerAngle = 0; disturbT = 0; spinKick = 0; hasStepped = false;
    gear = 1; shiftT = 0; shiftTotal = 0; shiftDir = 0; surgeT = 0;
    S.gear = 1; S.rpm = 0.18; S.shifting = false; S.shiftDir = 0; S.shiftT = 0; S.shiftTotal = 0; S.surge = 0;
    S.shiftStart = 0; S.shiftEngage = 0; S.shiftGear = 1;
    S.x = x; S.y = CFG.REST_H; S.z = z; S.qx = 0; S.qy = s; S.qz = 0; S.qw = c;
    S.vx = 0; S.vy = 0; S.vz = 0; S.avx = 0; S.avy = 0; S.avz = 0;
    S.heading = heading; S.vF = 0; S.vL = 0; S.yawRate = 0; S.speed = 0; S.visualY = 0;
    S._visX = x; S._visZ = z;
    S.contacts = 4;
    for (let i = 0; i < 4; i++) { S.susp[i] = REST_SUSP; S.steer[i] = 0; S.wheelRot[i] = 0; S.onGround[i] = true; }
  }

  /* launch the chassis upward — gravity (17 m/s²) brings it back for a ~1.9 m hop */
  function jump(vy) {
    if (!ready) return;
    chassis.applyImpulse({ x: 0, y: chassis.mass() * vy, z: 0 }, true);
  }

  /* collision/curb helpers: push the game-level correction back into the rigid body.
     addYawKick adds a steering-neutral yaw whip that decays over ~0.7 s (like the old spinVel). */
  function addYawKick(k) {
    if (!ready) return;
    spinKick = clamp(spinKick + k, -CFG.KICK_MAX, CFG.KICK_MAX);
    disturbT = 0.7;
    const av = chassis.angvel();
    chassis.setAngvel({ x: av.x, y: clamp(av.y + k, -3.2, 3.2), z: av.z }, true);
  }
  function commit(P) {
    if (!ready) return;
    const t = chassis.translation(), v = chassis.linvel();
    chassis.setTranslation({ x: P.x, y: t.y, z: P.z }, true);
    chassis.setLinvel({ x: P.vx, y: v.y, z: P.vz }, true);
  }

  /* rotate the chassis about the vertical by `a` radians (the kerb pushing the nose round) */
  function turn(a) {
    if (!ready) return;
    const r = chassis.rotation(), s = Math.sin(a * 0.5), c = Math.cos(a * 0.5);
    chassis.setRotation({ x: c * r.x + s * r.z, y: c * r.y + s * r.w, z: c * r.z - s * r.x, w: c * r.w - s * r.y }, true);
  }

  function startShift(dir, dur) {
    gear = clamp(gear + dir, 1, CFG.GEAR_TOPS.length);
    // lower gears shift a little faster (and get a gentler kick on engagement) so early shifts stay smooth
    if (dir > 0) dur *= 0.82 + 0.18 * (gear - 2) / Math.max(1, CFG.GEAR_TOPS.length - 2);
    shiftDir = dir; shiftT = dur; shiftTotal = dur; surgeT = 0;
    S.shiftStart = dir; S.shiftGear = gear;
  }
  function engageShift() {
    const dir = shiftDir;
    if (!dir) return;
    shiftDir = 0;
    // gentle pitch settle on the sprung chassis: upshift lifts the nose a touch, downshift dips it slightly
    const r = chassis.rotation();
    const lx = 1 - 2 * (r.y * r.y + r.z * r.z);
    const ly = 2 * (r.x * r.y + r.w * r.z);
    const lz = 2 * (r.x * r.z - r.w * r.y);
    const up = dir > 0;
    const idx = up ? clamp((gear - 2) / Math.max(1, CFG.GEAR_TOPS.length - 2), 0, 1) : 0;
    const J = up ? -CFG.SHIFT_KICK_UP * (0.38 + 0.62 * idx) : CFG.SHIFT_KICK_DOWN;
    chassis.applyTorqueImpulse({ x: lx * J, y: ly * J, z: lz * J }, true);
    if (up) surgeT = CFG.SHIFT_SURGE_T;
    S.shiftEngage = dir; S.shiftGear = gear;
  }

  function substep(dt, ctrl) {
    const s = read();
    const thr = ctrl.throttle, brk = ctrl.brake, hb = !!ctrl.handbrake, boost = !!ctrl.boosting;
    const cond = ctrl.condFactor, steer = ctrl.steer;
    const vmax = (boost ? CFG.VMAX_BOOST : CFG.VMAX) * cond;
    const avF = Math.abs(s.vF);
    const grounded = s.contacts > 0;
    if (disturbT > 0) {
      disturbT -= dt;
      spinKick *= Math.exp(-CFG.K_YAW_KICK_DECAY * dt);
      if (disturbT <= 0) { disturbT = 0; spinKick = 0; }
    }

    // ---- 6-speed gearbox: finish an in-progress shift, then check for the next one
    if (shiftT > 0) {
      shiftT -= dt;
      if (shiftT <= 0) { shiftT = 0; engageShift(); }
    }
    if (surgeT > 0) surgeT = Math.max(0, surgeT - dt);
    const kmh = avF * 3.6;
    if (s.vF < -0.5) {
      if (gear !== 0) { gear = 0; shiftT = 0; shiftDir = 0; surgeT = 0; }
    } else if (gear === 0) {
      gear = 1; // rolling out of reverse: first gear is ready
    }
    if (grounded && shiftT <= 0 && gear >= 1) {
      if (brk <= 0 && thr > 0 && gear < CFG.GEAR_TOPS.length && kmh >= CFG.GEAR_TOPS[gear - 1] - 0.3) {
        startShift(1, CFG.SHIFT_UP_T);
      } else if (gear > 1 && kmh <= CFG.GEAR_TOPS[gear - 2] * CFG.GEAR_DOWN) {
        startShift(-1, CFG.SHIFT_DOWN_T);
      }
    }
    const shifting = shiftT > 0;

    // ---- steering target: one curvature drives both the yaw rate and the visible wheel angle, so the car goes
    // where its tyres point: full lock when crawling, easing to CURVE_FAST at speed, capped by tyre grip
    const hbMul = hb ? CFG.YAW_HB_MUL : 1;
    const curve = Math.max(CFG.CURVE_FAST, Math.min(Math.tan(CFG.STEER_MAX) / CFG.WHEELBASE, CFG.YAW_LOW / Math.max(avF, 0.1)));
    const yawBase = Math.min(2.0, avF * curve, (CFG.FRIC_F * CFG.G * CFG.GRIP_USE) / Math.max(avF, 1.0));
    const yawMax = yawBase * hbMul * (grounded ? 1 : 0.28);
    const yawDes = -steer * yawMax * (s.vF < 0 ? -1 : 1) + (disturbT > 0 ? spinKick : 0);
    const maxAngle = Math.min(CFG.STEER_MAX, Math.atan(CFG.WHEELBASE * hbMul * (avF > 1 ? yawBase / avF : curve)));
    steerAngle += (-steer * maxAngle - steerAngle) * (1 - Math.exp(-CFG.STEER_RATE * dt));

    // ---- engine / brakes / reverse (drive is cut while a shift is in progress)
    let engineTotal = 0, brakeVal = 0;
    if (grounded && !shifting) {
      if (brk > 0 && s.vF > 0.4) {
        brakeVal = CFG.BRAKE * brk;
      } else if (brk > 0) {
        if (s.vF > -CFG.REVERSE_VMAX) engineTotal = -CFG.MASS * CFG.REVERSE_ACC * cond * brk;
      } else if (thr > 0) {
        // same curve as the old model: A * (1 - clamp(v,0,vmax)/vmax * 0.72), now delivered through the tyres
        const ratio = Math.min(Math.max(0, s.vF), vmax) / vmax;
        const pull = gear >= 1 ? (CFG.GEAR_PULL[Math.min(gear, CFG.GEAR_TOPS.length) - 1] || 1) : 1;
        const surgeU = surgeT > 0 ? clamp(1 - surgeT / CFG.SHIFT_SURGE_T, 0, 1) : 0;
        const surgeMul = 1 + (surgeT > 0 ? CFG.SHIFT_SURGE * Math.sin(Math.PI * surgeU) : 0);
        engineTotal = CFG.MASS * (boost ? CFG.A_BOOST : CFG.A_NORM) * cond * Math.max(0, 1 - ratio * 0.72) * thr * pull * surgeMul;
      }
    }
    for (let i = 0; i < 4; i++) {
      const front = i < 2;
      vehicle.setWheelSteering(i, front ? steerAngle : 0);
      vehicle.setWheelEngineForce(i, engineTotal * 0.25);
      let b = 0;
      if (hb) b = front ? CFG.HB_BRAKE * 0.25 : CFG.HB_BRAKE;
      if (brakeVal > 0) b = brakeVal * (front ? 0.55 : 0.45);
      vehicle.setWheelBrake(i, b);
      const base = front ? CFG.FRIC_F : CFG.FRIC_R;
      vehicle.setWheelFrictionSlip(i, (!front && hb) ? CFG.FRIC_HB : base);
    }

    // ---- aerodynamic drag + rolling resistance (central impulses, no tyre traction needed)
    const sp = Math.hypot(s.vx, s.vz);
    if (sp > 0.01) {
      const kd = grounded ? (0.018 + 0.0011 * sp) : (0.004 + 0.00025 * sp);
      const dv = Math.min(sp, kd * sp * dt);
      chassis.applyImpulse({ x: -(s.vx / sp) * dv * CFG.MASS, y: 0, z: -(s.vz / sp) * dv * CFG.MASS }, true);
    }
    if (grounded && thr <= 0 && brk <= 0) {
      const roll = (2.2 + avF * 0.045) * dt;
      const dv = Math.min(avF, roll) * Math.sign(s.vF);
      if (dv !== 0) {
        const fx = Math.sin(s.heading), fz = Math.cos(s.heading);
        chassis.applyImpulse({ x: -fx * dv * CFG.MASS, y: 0, z: -fz * dv * CFG.MASS }, true);
      }
    }
    // hills and slipstream: a push (m/s²) along the car's nose
    if (grounded && ctrl.push && avF > 1) {
      const dv = ctrl.push * dt * CFG.MASS;
      chassis.applyImpulse({ x: Math.sin(s.heading) * dv, y: 0, z: Math.cos(s.heading) * dv }, true);
    }
    // clutch / engine braking during the shift pause: the car visibly (and audibly) catches its breath
    if (shifting && grounded && avF > 0.01) {
      const dv = Math.min(avF, CFG.SHIFT_DRAG * dt) * Math.sign(s.vF);
      const fx = Math.sin(s.heading), fz = Math.cos(s.heading);
      chassis.applyImpulse({ x: -fx * dv * CFG.MASS, y: 0, z: -fz * dv * CFG.MASS }, true);
    }

    // ---- let Rapier apply suspension + tyre impulses
    vehicle.updateVehicle(dt, RAPIER.QueryFilterFlags.EXCLUDE_DYNAMIC);

    // ---- stability / yaw assist (after wheel impulses): tracks the steering target, holds attitude
    const av = chassis.angvel();
    const kYaw = grounded ? (hb ? CFG.K_YAW_HB : CFG.K_YAW) : CFG.K_YAW_AIR;
    // a collision yaw whip is enforced directly (steering-neutral, decaying at K_YAW_KICK_DECAY)
    let y = (grounded && disturbT > 0) ? yawDes : av.y + (yawDes - av.y) * (1 - Math.exp(-kYaw * dt));
    if (grounded && disturbT <= 0) {
      const cap = hb ? CFG.YAW_CAP_HB : CFG.YAW_CAP;
      y = Math.max(-cap, Math.min(cap, y));
    }
    let rx = av.x, rz = av.z;
    if (!grounded) {
      const f = Math.exp(-CFG.K_AIR_ATT * dt); rx *= f; rz *= f;
    } else {
      const f = Math.exp(-CFG.K_GROUND_ATT * dt); rx *= f; rz *= f;
    }
    chassis.setAngvel({ x: rx, y, z: rz }, true);

    world.timestep = dt;
    world.step();
    hasStepped = true;
  }

  /* advance the car by dt with the given control inputs; returns the shared state snapshot S */
  function step(dt, ctrl) {
    if (!ready) return S;
    S.shiftStart = 0; S.shiftEngage = 0; // one-frame gearbox events for audio / camera / HUD
    // phones run a single physics substep per 60 fps frame (two at 30 fps) to halve simulation CPU
    const sub = IS_MOBILE ? 1 / 50 : CFG.SUBSTEP, maxN = IS_MOBILE ? 2 : 8;
    const n = Math.max(1, Math.min(maxN, Math.ceil(dt / sub - 1e-6)));
    const h = dt / n;
    for (let i = 0; i < n; i++) substep(h, ctrl);
    return read();
  }

  /* the same car without the rigid body, for the rivals: acceleration (m/s²) flat out at speed v on the level, engine less drag */
  const drag = (v) => (0.018 + 0.0011 * v) * v; // as in substep
  function motor(v, boost, g) {
    const vmax = boost ? CFG.VMAX_BOOST : CFG.VMAX;
    return (boost ? CFG.A_BOOST : CFG.A_NORM) * (1 - 0.72 * Math.min(1, v / vmax)) * CFG.GEAR_PULL[g - 1] - drag(v);
  }
  function topSpeed(boost) { let v = 40; while (motor(v, boost, 6) > 0) v += 0.1; return v; }

  return {
    CFG, REST_SUSP, motor, drag, topSpeed, state: S,
    init, reset, jump, step, read, commit, addYawKick, turn,
    isReady: () => ready,
    body: () => chassis,
    controller: () => vehicle,
    world: () => world,
  };
})();
