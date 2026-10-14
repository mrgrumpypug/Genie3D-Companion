# Genie Scan 2.0 — Capture Protocol & Motion Shutter

The defining feature of Companion 2.0 is **Guided Orbit Scan**: capturing consistent multi-view photography without manual button pressing.

## Motion Delta Formulation

Given previous captured keyframe pose $T_{k-1} = [R_{k-1} \mid p_{k-1}]$ and current camera frame $T_t = [R_t \mid p_t]$:

1. **Euclidean Displacement**:
   $$\Delta d = \|p_t - p_{k-1}\|_2$$
   Trigger condition: $\Delta d \ge 0.15\text{ m}$ (15 cm).

2. **Rotational Change**:
   $$\Delta \theta = 2 \arccos\left(\min(1.0, |q_t \cdot q_{k-1}|)\right)$$
   Trigger condition: $\Delta \theta \ge 12^\circ$ (0.21 rad).

3. **Motion Blur Suppression (Velocity Guard)**:
   $$v_t = \frac{\|p_t - p_{t-\Delta t}\|_2}{\Delta t}$$
   If $v_t > 0.4\text{ m/s}$, shutter triggering is temporarily held until the user stabilizes their movement.

## Viewpoint Coverage & Sector Discretization

The azimuth angle around the estimated subject center is divided into 36 equal sectors of $10^\circ$ each. As the user walks in a complete circle around the object, the circular HUD indicator highlights completed sectors in green and alerts the user to missing coverage gaps.

Upper and lower orbits are supported to provide optimal vertical parallax for 3D reconstruction.
