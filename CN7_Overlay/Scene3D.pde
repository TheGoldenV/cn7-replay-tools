/* ============================================================================
   3D — the drive rebuilt as a scene you can fly around.

   Everything here comes out of the log. The road surface, the lane lines, the
   road edges and openpilot's own predicted path are read from the -scene.bin
   written alongside the CSV; the cars, the wheels, the lights and the two
   steering arcs are built from the CAN channels already in the table.

   AXES.  openpilot's model frame is x forward, y LEFT, z DOWN — confirmed
   against this log rather than assumed: the model's path, the lane centre and
   the road-edge centre all bend to negative y when the wheel goes right
   (r = -0.78, -0.56, -0.57 against steering angle, +0.88 against openpilot's
   own curvature, which is positive-left). Vertical was settled against GPS:
   the model's z runs slightly negative where the road climbs.

   Processing's axes are x right, y down, z toward the viewer, so a model point
   lands at (-y, z, -x) — that single mapping lives in vtx3()/vtxU() and the
   Mirror button flips it for anyone who wants to argue with the evidence.

   The model frame's origin is the road-facing camera. Lead distance in the CSV
   is measured 1.52 m further forward (openpilot's RADAR_TO_CAMERA), which puts
   the front bumper at x = +1.52 — that is where the car is drawn from.
   ============================================================================ */

// ---- the scene track -------------------------------------------------------
float[] sceneData = null;
int sceneN = 0, sceneStride = 0;
int SNP = 33, SNL = 4, SNE = 2, SND = 3;
int offProbs = 0, offEdges = 0, offPath = 0, offLeads = 0;
String sceneNote = "";

// ---- what gets drawn -------------------------------------------------------
boolean showGround  = true;    // road surface and the scrolling grid
boolean showLanes   = true;    // the model's lane lines, faded by confidence
boolean showEdges   = true;    // road edges, drawn as a low kerb
boolean showPath    = true;    // openpilot's predicted path
boolean showArcDes  = true;    // where openpilot wants the car to go
boolean showArcAct  = true;    // where the front wheels are actually pointing
boolean showLeads   = true;    // the model's lead hypotheses as cars
boolean showTags    = true;    // distance label over a lead
boolean showSky     = true;    // opaque backdrop (off = transparent, for AR)
boolean sceneFlip   = false;   // mirror the whole world left/right

// ---- camera ----------------------------------------------------------------
float camYaw = 0, camPitch = 0.30, camDist = 21, camAhead = 12, camLift = 1.5;
int camPreset = 1;
boolean orbiting = false;
float orbitX, orbitY, orbitYaw, orbitPitch;

// ---- labels: positioned in 3D, drawn in 2D so the type stays crisp ---------
ArrayList<float[]> tagXY = new ArrayList<float[]>();     // screen x, y
ArrayList<String>  tagTxt = new ArrayList<String>();

// ---- buffers ---------------------------------------------------------------
PGraphics sceneG = null;       // preview
PGraphics sceneX = null;       // export, at full video resolution

// ---- car, from openpilot's own parameters for the CN7 ----------------------
final float WHEELBASE = 2.72, STEER_RATIO = 12.9;
final float CAR_L = 4.67, CAR_W = 1.83;
final float NOSE = 1.52;                    // front bumper, ahead of the camera
final float AXLE_F = NOSE - 0.90, AXLE_R = NOSE - 0.90 - WHEELBASE;

// ---- colours ---------------------------------------------------------------
color C_SKY_T = color(11, 15, 24);
color C_SKY_B = color(24, 31, 44);
color C_ROAD  = color(30, 36, 47);
color C_GRID  = color(70, 84, 106);
color C_LANE  = color(232, 240, 255);
color C_EDGE  = color(120, 134, 158);
color C_EGO   = color(138, 151, 172);
color C_LEAD  = color(110, 132, 168);

float[] odo = null;            // metres travelled at each frame, for the grid

// ================================================================= loading ==
void loadSceneTrack(String csvPath) {
  sceneData = null; sceneN = 0; sceneNote = "";
  String base = csvPath;
  if (base.toLowerCase().endsWith("-telemetry.csv")) base = base.substring(0, base.length() - 14);
  String binPath = base + "-scene.bin";
  if (!new File(binPath).exists()) {
    sceneNote = "no scene track beside this CSV — re-convert the rlog for lane lines and the model path";
    return;
  }
  try {
    byte[] b = loadBytes(binPath);
    if (b == null || b.length < 28) { sceneNote = "scene file is too short to read"; return; }
    java.nio.ByteBuffer bb = java.nio.ByteBuffer.wrap(b).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    if (bb.get() != 'C' || bb.get() != 'N' || bb.get() != '7' || bb.get() != 'S') {
      sceneNote = "that isn't a scene file"; return;
    }
    int ver = bb.getInt();
    if (ver != 1) { sceneNote = "scene file version " + ver + " — this sketch reads version 1"; return; }
    sceneN = bb.getInt(); SNP = bb.getInt(); SNL = bb.getInt(); SNE = bb.getInt(); SND = bb.getInt();
    sceneStride = SNL * 2 * SNP + SNL + SNE * 2 * SNP + 3 * SNP + SND * 4;
    offProbs = SNL * 2 * SNP;
    offEdges = offProbs + SNL;
    offPath  = offEdges + SNE * 2 * SNP;
    offLeads = offPath + 3 * SNP;
    long need = 28L + (long) sceneN * sceneStride * 4L;
    if (b.length < need) {
      sceneNote = "scene file is truncated (" + b.length + " of " + need + " bytes)";
      sceneN = (int) ((b.length - 28) / (sceneStride * 4));
      if (sceneN <= 0) { sceneData = null; return; }
    }
    sceneData = new float[sceneN * sceneStride];
    bb.asFloatBuffer().get(sceneData);
    sceneNote = sceneN + " scene frames";
  } catch (Exception e) {
    sceneData = null; sceneN = 0;
    sceneNote = "couldn't read the scene file";
    println(e);
  }
}

/* distance travelled, so the ground grid scrolls at the speed the car was doing */
void buildOdo() {
  odo = null;
  if (telem == null || nRows == 0) return;
  odo = new float[nRows];
  float d = 0;
  for (int i = 0; i < nRows; i++) {
    float v = numAt("vEgo", i);
    if (v == 0) v = numAt("speedKph", i) / 3.6;
    d += abs(v) / fps;
    odo[i] = d;
  }
}

boolean sceneReady() { return sceneData != null && sceneN > 0; }

// ------------------------------------------------------------- accessors ----
float sc(int fr, int off) {
  if (sceneData == null || sceneN == 0) return 0;
  int i = constrain(fr, 0, sceneN - 1) * sceneStride + off;
  return (i >= 0 && i < sceneData.length) ? sceneData[i] : 0;
}
float laneX(int fr, int li, int p) { return sc(fr, li * 2 * SNP + p); }
float laneY(int fr, int li, int p) { return sc(fr, li * 2 * SNP + SNP + p); }
float laneProb(int fr, int li)     { return sc(fr, offProbs + li); }
float edgeX(int fr, int ei, int p) { return sc(fr, offEdges + ei * 2 * SNP + p); }
float edgeY(int fr, int ei, int p) { return sc(fr, offEdges + ei * 2 * SNP + SNP + p); }
float pathX(int fr, int p) { return sc(fr, offPath + p); }
float pathY(int fr, int p) { return sc(fr, offPath + SNP + p); }
float pathZ(int fr, int p) { return sc(fr, offPath + 2 * SNP + p); }
float leadLX(int fr, int i) { return sc(fr, offLeads + i * 4); }
float leadLY(int fr, int i) { return sc(fr, offLeads + i * 4 + 1); }
float leadLV(int fr, int i) { return sc(fr, offLeads + i * 4 + 2); }
float leadLP(int fr, int i) { return sc(fr, offLeads + i * 4 + 3); }

// =================================================== model space → screen ===
/* model: x forward, y left, z down   →   Processing: x right, y down, z at you */
void vtx3(PGraphics g, float x, float y, float z) {
  g.vertex(sceneFlip ? y : -y, z, -x);
}
/* the same, authored with "up" instead of openpilot's downward z */
void vtxU(PGraphics g, float x, float y, float up) {
  g.vertex(sceneFlip ? y : -y, -up, -x);
}

/* a circular arc of curvature k (positive = LEFT, openpilot's own sign),
   sampled by arc length — stays honest where a parabola would fly apart */
/* one decimal, dot not comma, whatever the machine's locale says */
String num1(float v) { return String.format(java.util.Locale.US, "%.1f", v); }

float arcAtX(float k, float s) { return (abs(k) < 1e-5) ? s : sin(k * s) / k; }
float arcAtY(float k, float s) { return (abs(k) < 1e-5) ? 0 : (1 - cos(k * s)) / k; }

/* curvature the front wheels are actually describing, positive = LEFT */
float steerCurv(int row) {
  float deg = numAt("steeringAngleDeg", row);
  return -tan(radians(deg / STEER_RATIO)) / WHEELBASE;
}
float desiredCurv(int row) {
  if (hasCol("desiredCurvature")) return numAt("desiredCurvature", row);
  if (hasCol("cmdCurvature")) return numAt("cmdCurvature", row);
  return 0;
}

// ============================================================== rendering ===
PGraphics sceneBuffer(float w, float h) {
  int iw = max(160, (floor(w) / 8) * 8), ih = max(120, (floor(h) / 8) * 8);
  if (sceneG == null || sceneG.width != iw || sceneG.height != ih) {
    sceneG = createGraphics(iw, ih, P3D);
  }
  return sceneG;
}

void setSceneCamera(PGraphics g) {
  g.perspective(radians(46), g.width / (float) g.height, 0.4, 900);
  float tx = 0, ty = -camLift, tz = -camAhead;               // what we look at
  if (camPreset == 2) {                                      // cockpit
    g.camera(0, -1.25, 0.6, 0, -1.15, -40, 0, 1, 0);
    return;
  }
  float ex = tx + camDist * cos(camPitch) * sin(camYaw);
  float ey = ty - camDist * sin(camPitch);
  float ez = tz + camDist * cos(camPitch) * cos(camYaw);
  // Processing's own default camera passes up = (0,1,0) and that is what puts
  // world +y downward on screen, the way every 2D coordinate in the sketch
  // already works. Passing (0,-1,0) spins the whole view through 180°.
  g.camera(ex, ey, ez, tx, ty, tz, 0, 1, 0);
}

void applyCamPreset(int p) {
  camPreset = p;
  // tuned so the car sits in the lower part of the frame with the road running
  // away from it — the screen position of the origin is
  //   0.5 + (lift*cos p + ahead*sin p) / ((dist + lift*sin p - ahead*cos p) * 2tan(fov/2))
  if (p == 0) { camYaw = 0;    camPitch = 0.12; camDist = 16; camAhead = 6;  camLift = 1.35; }
  if (p == 1) { camYaw = 0;    camPitch = 0.30; camDist = 24; camAhead = 9;  camLift = 1.5; }
  if (p == 2) { camYaw = 0;    camPitch = 0.10; camDist = 0;  camAhead = 30; camLift = 1.2; }
  if (p == 3) { camYaw = 0;    camPitch = 1.20; camDist = 40; camAhead = 10; camLift = 0;   }
  if (p == 4) { camYaw = 1.25; camPitch = 0.20; camDist = 18; camAhead = 5;  camLift = 1.4; }
}

/* The whole scene, into whichever buffer is handed in. The caller owns
   beginDraw()/endDraw() — in the export the HUD is drawn into this same
   buffer afterwards. */
void renderScene(PGraphics g, int row) {
  tagXY.clear(); tagTxt.clear();
  if (showSky) {
    g.background(C_SKY_B);
    // a plain vertical wash, drawn before the camera moves. Depth testing is off
    // for it, so it writes no depth and the scene draws over it normally.
    g.hint(DISABLE_DEPTH_TEST);
    g.noStroke();
    int bands = 40;
    for (int i = 0; i < bands; i++) {
      g.fill(lerpColor(C_SKY_T, C_SKY_B, i / (float) (bands - 1)));
      g.rect(0, g.height * i / (float) bands, g.width, g.height / (float) bands + 1);
    }
    g.hint(ENABLE_DEPTH_TEST);
  } else {
    g.clear();
  }
  g.pushMatrix();
  setSceneCamera(g);
  g.noStroke();

  if (showGround) drawGround(g, row);
  if (showEdges && sceneReady()) drawRoadEdges(g, row);
  if (showLanes && sceneReady()) drawLaneLines(g, row);
  if (showPath  && sceneReady()) drawModelPath(g, row);
  if (showArcDes) drawArcBand(g, row, desiredCurv(row), color(80, 168, 255), 0.34, 0.60, -0.11);
  if (showArcAct) drawArcBand(g, row, steerCurv(row),   color(255, 216, 77), 0.15, 0.95, -0.17);
  if (showLeads) drawLeadCars(g, row);
  if (camPreset != 2) drawEgoCar(g, row);   // from the driver's seat we are inside it

  g.popMatrix();

  // back to the default view so labels — and, in the export, the HUD — land in
  // plain screen coordinates
  g.camera();
  g.perspective();
  g.hint(DISABLE_DEPTH_TEST);
  drawTags(g);
  g.hint(ENABLE_DEPTH_TEST);
}

/* floating labels, in screen space: P3D's text at metre-scale sizes spaces its
   glyphs badly, and this keeps them readable at any camera distance */
void drawTags(PGraphics g) {
  if (tagXY.size() == 0) return;
  float ts = max(11, g.height * 0.019);
  g.textFont(fMono); g.textSize(ts); g.textAlign(CENTER, CENTER);
  for (int i = 0; i < tagXY.size(); i++) {
    float[] xy = tagXY.get(i);
    if (xy[0] < -80 || xy[0] > g.width + 80 || xy[1] < -40 || xy[1] > g.height + 40) continue;
    String t = tagTxt.get(i);
    float w = g.textWidth(t) + ts * 0.9, h = ts * 1.6;
    g.noStroke(); g.fill(8, 10, 14, 170);
    g.rect(xy[0] - w / 2, xy[1] - h / 2, w, h, h * 0.3);
    g.fill(226, 234, 248);
    g.text(t, xy[0], xy[1] - 1);
  }
  g.textAlign(LEFT, TOP);
}

/* preview: the scene at the size of the stage rectangle */
PImage scenePreview() {
  PGraphics g = sceneBuffer(vw, vh);
  g.beginDraw();
  renderScene(g, idx);
  g.endDraw();
  return g;
}

// ----------------------------------------------------------------- ground ---
void drawGround(PGraphics g, int row) {
  float far = 230, halfW = 44;
  int bands = 24;
  g.noStroke();
  for (int i = 0; i < bands; i++) {
    float x0 = -20 + (far + 20) * i / (float) bands;
    float x1 = -20 + (far + 20) * (i + 1) / (float) bands;
    float a0 = groundFade(x0), a1 = groundFade(x1);
    g.beginShape(QUADS);
    g.fill(red(C_ROAD), green(C_ROAD), blue(C_ROAD), a0); vtx3(g, x0, -halfW, 0); vtx3(g, x0, halfW, 0);
    g.fill(red(C_ROAD), green(C_ROAD), blue(C_ROAD), a1); vtx3(g, x1, halfW, 0);  vtx3(g, x1, -halfW, 0);
    g.endShape();
  }
  // grid, scrolling with the odometer so the speed reads on the ground
  float shift = (odo != null && row < odo.length) ? (odo[row] % 10.0) : 0;
  g.strokeWeight(1);
  g.beginShape(LINES);
  for (float x = -10; x < far; x += 10) {
    float gx = x - shift;
    float a = groundFade(gx) * 0.55;
    if (a < 4) continue;
    g.stroke(red(C_GRID), green(C_GRID), blue(C_GRID), a);
    vtx3(g, gx, -halfW, -0.01); vtx3(g, gx, halfW, -0.01);
  }
  for (float y = -halfW; y <= halfW; y += 5) {
    if (abs(y) > 24) continue;
    g.stroke(red(C_GRID), green(C_GRID), blue(C_GRID), 40);
    vtx3(g, -10, y, -0.01);
    g.stroke(red(C_GRID), green(C_GRID), blue(C_GRID), 0);
    vtx3(g, far, y, -0.01);
  }
  g.endShape();
  g.noStroke();
}

float groundFade(float x) { return constrain(map(x, 40, 210, 235, 0), 0, 235); }

// ------------------------------------------------------------ lane lines ----
void drawLaneLines(PGraphics g, int row) {
  for (int li = 0; li < SNL; li++) {
    float p = laneProb(row, li);
    if (p < 0.08) continue;
    float wid = 0.09 + 0.05 * p;
    g.noStroke();
    g.beginShape(QUAD_STRIP);
    for (int i = 0; i < SNP; i++) {
      float x = laneX(row, li, i), y = laneY(row, li, i);
      if (x > 170) break;
      float a = p * 255 * (groundFade(x) / 235.0);
      g.fill(red(C_LANE), green(C_LANE), blue(C_LANE), a);
      vtx3(g, x, y + wid, -0.02);
      vtx3(g, x, y - wid, -0.02);
    }
    g.endShape();
  }
}

// ------------------------------------------------------------ road edges ----
void drawRoadEdges(PGraphics g, int row) {
  for (int ei = 0; ei < SNE; ei++) {
    g.noStroke();
    g.beginShape(QUAD_STRIP);
    for (int i = 0; i < SNP; i++) {
      float x = edgeX(row, ei, i), y = edgeY(row, ei, i);
      if (x > 150) break;
      float a = 150 * (groundFade(x) / 235.0);
      g.fill(red(C_EDGE), green(C_EDGE), blue(C_EDGE), a);
      vtx3(g, x, y, -0.35);          // a low kerb, so the road has sides
      g.fill(red(C_EDGE), green(C_EDGE), blue(C_EDGE), a * 0.25);
      vtx3(g, x, y, -0.01);
    }
    g.endShape();
  }
}

// ------------------------------------------------------- the model's path ---
void drawModelPath(PGraphics g, int row) {
  boolean lat = boolAt("latActive", row) || boolAt("madsActive", row);
  float accel = hasCol("aEgo") ? numAt("aEgo", row) : numAt("accelG", row) * 9.81;
  boolean braking = boolAt("brakePressed", row) || numAt("brakeBar", row) > 0.3 || accel < -0.6;

  color base = lat ? C_OP : C_DRV;
  if (braking) base = C_BRK;
  else if (accel > 0.6) base = lerpColor(base, color(120, 255, 180), 0.45);

  g.noStroke();
  g.beginShape(QUAD_STRIP);
  for (int i = 0; i < SNP; i++) {
    float x = pathX(row, i), y = pathY(row, i), z = pathZ(row, i);
    if (x > 120) break;
    float t = i / (float) (SNP - 1);
    float wid = lerp(1.05, 0.42, t);
    float a = 200 * (1 - t) * (1 - t) + 18;
    g.fill(red(base), green(base), blue(base), a);
    vtx3(g, x, y + wid, z - 0.06);
    vtx3(g, x, y - wid, z - 0.06);
  }
  g.endShape();
}

/* a constant-curvature band — openpilot's ask, or what the wheels are doing */
void drawArcBand(PGraphics g, int row, float k, color c, float wid, float alphaMul, float lift) {
  float v = numAt("speedKph", row) / 3.6;
  float len = constrain(v * 2.6, 14, 80);
  g.noStroke();
  g.beginShape(QUAD_STRIP);
  int steps = 40;
  for (int i = 0; i <= steps; i++) {
    float s = len * i / (float) steps;
    float x = arcAtX(k, s), y = arcAtY(k, s);
    float t = i / (float) steps;
    float a = (210 * (1 - t) + 20) * alphaMul;
    g.fill(red(c), green(c), blue(c), a);
    vtx3(g, x, y + wid, lift);
    vtx3(g, x, y - wid, lift);
  }
  g.endShape();
}

// ================================================================== cars ====
/* one box, six faces, shaded by hand — no GL lights, so it looks the same
   everywhere and in the export */
void boxU(PGraphics g, float x0, float x1, float y0, float y1, float u0, float u1,
          color c, float a) {
  float r = red(c), gg = green(c), b = blue(c);
  g.beginShape(QUADS);
  // top
  g.fill(r * 1.00, gg * 1.00, b * 1.00, a);
  vtxU(g, x0, y0, u1); vtxU(g, x1, y0, u1); vtxU(g, x1, y1, u1); vtxU(g, x0, y1, u1);
  // sides
  g.fill(r * 0.74, gg * 0.74, b * 0.74, a);
  vtxU(g, x0, y0, u0); vtxU(g, x1, y0, u0); vtxU(g, x1, y0, u1); vtxU(g, x0, y0, u1);
  vtxU(g, x0, y1, u0); vtxU(g, x1, y1, u0); vtxU(g, x1, y1, u1); vtxU(g, x0, y1, u1);
  // front and back
  g.fill(r * 0.58, gg * 0.58, b * 0.58, a);
  vtxU(g, x1, y0, u0); vtxU(g, x1, y1, u0); vtxU(g, x1, y1, u1); vtxU(g, x1, y0, u1);
  vtxU(g, x0, y0, u0); vtxU(g, x0, y1, u0); vtxU(g, x0, y1, u1); vtxU(g, x0, y0, u1);
  // underside
  g.fill(r * 0.30, gg * 0.30, b * 0.30, a);
  vtxU(g, x0, y0, u0); vtxU(g, x1, y0, u0); vtxU(g, x1, y1, u0); vtxU(g, x0, y1, u0);
  g.endShape();
}

/* a flat panel on the back or front of a car — lights, mostly */
void panelU(PGraphics g, float x, float y0, float y1, float u0, float u1, color c, float a) {
  g.beginShape(QUADS);
  g.fill(red(c), green(c), blue(c), a);
  vtxU(g, x, y0, u0); vtxU(g, x, y1, u0); vtxU(g, x, y1, u1); vtxU(g, x, y0, u1);
  g.endShape();
}

/* a road wheel: tread band plus both faces, steered about its own vertical axis */
void wheelU(PGraphics g, float cx, float cy, float r, float halfW, float steerLeft, color c, float a) {
  int seg = 16;
  float cs = cos(steerLeft), sn = sin(steerLeft);
  g.beginShape(QUAD_STRIP);
  for (int i = 0; i <= seg; i++) {
    float th = TWO_PI * i / seg;
    float dx = cos(th) * r, du = sin(th) * r;
    float shade = 0.60 + 0.40 * max(0, sin(th));
    g.fill(red(c) * shade, green(c) * shade, blue(c) * shade, a);
    float px = cx + dx * cs, py = cy + dx * sn;
    vtxU(g, px - halfW * sn, py + halfW * cs, r + du);
    vtxU(g, px + halfW * sn, py - halfW * cs, r + du);
  }
  g.endShape();
  for (int side = -1; side <= 1; side += 2) {
    g.beginShape(TRIANGLE_FAN);
    g.fill(red(c) * 1.25, green(c) * 1.25, blue(c) * 1.25, a);
    vtxU(g, cx + side * halfW * (-sn), cy + side * halfW * cs, r);
    for (int i = 0; i <= seg; i++) {
      float th = TWO_PI * i / seg;
      float px = cx + cos(th) * r * cs, py = cy + cos(th) * r * sn;
      vtxU(g, px - side * halfW * sn, py + side * halfW * cs, r + sin(th) * r);
    }
    g.endShape();
  }
}

/* the greenhouse, with the roof pulled in at both ends — the rake is what makes
   the silhouette read as a car from the side rather than a box on a slab */
void cabinU(PGraphics g, float x0, float x1, float hw, float u0, float u1, color c, float a) {
  float bk = (x1 - x0) * 0.22, fr = (x1 - x0) * 0.30, tw = hw - 0.06;
  float r = red(c), gg = green(c), b = blue(c);
  g.beginShape(QUADS);
  g.fill(r * 1.05, gg * 1.05, b * 1.05, a);                        // roof
  vtxU(g, x0 + bk, -tw, u1); vtxU(g, x1 - fr, -tw, u1);
  vtxU(g, x1 - fr,  tw, u1); vtxU(g, x0 + bk,  tw, u1);
  g.fill(r * 0.86, gg * 0.86, b * 0.86, a);                        // windscreen
  vtxU(g, x1, -hw, u0); vtxU(g, x1, hw, u0);
  vtxU(g, x1 - fr, tw, u1); vtxU(g, x1 - fr, -tw, u1);
  g.fill(r * 0.70, gg * 0.70, b * 0.70, a);                        // rear glass
  vtxU(g, x0, -hw, u0); vtxU(g, x0, hw, u0);
  vtxU(g, x0 + bk, tw, u1); vtxU(g, x0 + bk, -tw, u1);
  g.fill(r * 0.62, gg * 0.62, b * 0.62, a);                        // side glass
  vtxU(g, x0, -hw, u0); vtxU(g, x1, -hw, u0);
  vtxU(g, x1 - fr, -tw, u1); vtxU(g, x0 + bk, -tw, u1);
  vtxU(g, x0,  hw, u0); vtxU(g, x1,  hw, u0);
  vtxU(g, x1 - fr,  tw, u1); vtxU(g, x0 + bk,  tw, u1);
  g.endShape();
}

/* one car, built between its own bumpers, so the ego and the leads share it */
void carShape(PGraphics g, float rear, float nose, float hw, color body, float a,
              float steerLeft, boolean brakeOn, boolean blinkL, boolean blinkR, boolean blinkOn) {
  color tyre = color(30, 34, 42);
  float axleF = nose - 0.88, axleR = rear + 0.86;
  wheelU(g, axleF, +hw - 0.04, 0.33, 0.11, steerLeft, tyre, a);
  wheelU(g, axleF, -hw + 0.04, 0.33, 0.11, steerLeft, tyre, a);
  wheelU(g, axleR, +hw - 0.04, 0.33, 0.11, 0, tyre, a);
  wheelU(g, axleR, -hw + 0.04, 0.33, 0.11, 0, tyre, a);

  boxU(g, rear, nose, -hw + 0.10, hw - 0.10, 0.30, 0.80, body, a);
  cabinU(g, rear + (nose - rear) * 0.20, nose - (nose - rear) * 0.32, hw - 0.20, 0.80, 1.34,
         lerpColor(body, color(16, 21, 31), 0.74), a);

  color tl = brakeOn ? color(255, 62, 50) : color(118, 30, 28);
  float ta = (brakeOn ? 255 : 180) * (a / 255.0);
  panelU(g, rear - 0.01, -hw + 0.16, -hw + 0.66, 0.50, 0.70, tl, ta);
  panelU(g, rear - 0.01,  hw - 0.66,  hw - 0.16, 0.50, 0.70, tl, ta);
  if (brakeOn) panelU(g, rear + 0.72, -0.24, 0.24, 1.30, 1.37, color(255, 72, 58), a);

  panelU(g, nose + 0.01, -hw + 0.18, -hw + 0.62, 0.52, 0.72, color(240, 244, 255), a * 0.85);
  panelU(g, nose + 0.01,  hw - 0.62,  hw - 0.18, 0.52, 0.72, color(240, 244, 255), a * 0.85);

  color amber = color(255, 170, 30);
  if (blinkL && blinkOn) {
    panelU(g, nose + 0.02,  hw - 0.66,  hw - 0.20, 0.38, 0.50, amber, a);
    panelU(g, rear - 0.02,  hw - 0.66,  hw - 0.20, 0.38, 0.50, amber, a);
  }
  if (blinkR && blinkOn) {
    panelU(g, nose + 0.02, -hw + 0.20, -hw + 0.66, 0.38, 0.50, amber, a);
    panelU(g, rear - 0.02, -hw + 0.20, -hw + 0.66, 0.38, 0.50, amber, a);
  }
}

/* the car the log came from */
void drawEgoCar(PGraphics g, int row) {
  float steerLeft = -radians(numAt("steeringAngleDeg", row) / STEER_RATIO);
  boolean braking = boolAt("brakePressed", row) || numAt("brakeBar", row) > 0.3
                    || numAt("brakeLightCan", row) > 0.5;
  boolean lat = boolAt("latActive", row) || boolAt("madsActive", row);
  boolean blinkOn = ((row / 8) % 2) == 0;          // frame-locked, so exports match
  color body = lat ? lerpColor(C_EGO, C_OP, 0.13) : C_EGO;
  boolean blinkL = boolAt("leftBlinker", row), blinkR = boolAt("rightBlinker", row);

  carShape(g, NOSE - CAR_L, NOSE, CAR_W / 2, body, 255, steerLeft, braking,
           blinkL, blinkR, blinkOn);

  // corner lamps are honest but tiny from most angles, so the indicator also
  // throws chevrons onto the road — readable from any camera
  if (blinkOn && (blinkL || blinkR)) {
    if (blinkL) blinkerChevrons(g, +1);
    if (blinkR) blinkerChevrons(g, -1);
  }

  // blind spot monitor, when the car reports one
  if (boolAt("leftBlindspot", row))  blindZone(g, +1);
  if (boolAt("rightBlindspot", row)) blindZone(g, -1);
}

/* the patch of road the blind spot monitor is unhappy about */
void blindZone(PGraphics g, int side) {
  float x0 = NOSE - CAR_L - 3.2, x1 = NOSE - CAR_L + 1.6;
  float y0 = side * 1.25, y1 = side * 4.1;
  g.noStroke();
  g.beginShape(QUADS);
  g.fill(255, 80, 70, 95);
  vtx3(g, x0, y0, -0.02); vtx3(g, x1, y0, -0.02);
  g.fill(255, 80, 70, 30);
  vtx3(g, x1, y1, -0.02); vtx3(g, x0, y1, -0.02);
  g.endShape();
}

/* three chevrons on the tarmac beside the car, pointing the way it is asking to
   go. side = +1 is left, which is +y in the model frame. */
void blinkerChevrons(PGraphics g, int side) {
  float xc = NOSE - CAR_L * 0.5;
  float[] alphas = { 225, 150, 85 };
  g.noStroke();
  for (int i = 0; i < 3; i++) {
    float y = side * (1.5 + i * 0.66);
    g.beginShape(TRIANGLES);
    g.fill(255, 170, 30, alphas[i]);
    vtx3(g, xc + 0.55, y - side * 0.12, -0.03);
    vtx3(g, xc - 0.55, y - side * 0.12, -0.03);
    vtx3(g, xc,        y + side * 0.42, -0.03);
    g.endShape();
  }
}

/* the cars in front. The model gives three hypotheses; the strongest is solid
   and the others are ghosts. Without a scene track the radar/lead columns in
   the CSV still put one car out there. */
void drawLeadCars(PGraphics g, int row) {
  if (sceneReady()) {
    for (int i = 0; i < SND; i++) {
      float p = leadLP(row, i);
      if (p < 0.25) continue;
      drawOtherCar(g, row, leadLX(row, i), leadLY(row, i), p, leadLV(row, i), i == 0);
    }
  } else if (hasCol("leadDRel") && numAt("leadDRel", row) > 0.5) {
    // radarState's yRel runs positive-RIGHT; the model frame is positive-LEFT
    drawOtherCar(g, row, numAt("leadDRel", row) + 1.52, -numAt("leadYRel", row),
                 max(numAt("leadProb", row), 0.6),
                 numAt("leadVRel", row) + numAt("speedKph", row) / 3.6, true);
  }
}

void drawOtherCar(PGraphics g, int row, float x, float y, float prob, float v, boolean primary) {
  float a = constrain(prob, 0, 1) * (primary ? 255 : 110);
  color c = primary ? C_LEAD : lerpColor(C_LEAD, C_SKY_B, 0.45);
  g.pushMatrix();
  g.translate(sceneFlip ? y : -y, 0, -x);
  carShape(g, -2.35, 2.32, 0.92, c, a, 0, false, false, false, false);
  g.popMatrix();

  if (showTags && primary) {
    tagXY.add(new float[]{ g.screenX(sceneFlip ? y : -y, -2.05, -x),
                           g.screenY(sceneFlip ? y : -y, -2.05, -x) });
    float vrel = v - numAt("speedKph", row) / 3.6;      // + is pulling away
    tagTxt.add(num1(x) + " m   " + (vrel >= 0 ? "+" : "") + num1(vrel) + " m/s");
  }
}

// =================================================== the panel's 3D section ==
float drawScenePanel() {
  float y = 86;
  fill(INK2); textFont(fReg); textSize(10.5); textAlign(LEFT, TOP);
  text("SCENE", 16, y);
  y += 15;

  float bw = (PANEL_W - 32 - 6) / 2;
  if (button("Ground",     16,           y, bw, 23, showGround)) showGround = !showGround;
  if (button("Lane lines", 16 + bw + 6,  y, bw, 23, showLanes))  showLanes  = !showLanes;
  y += 26;
  if (button("Road edges", 16,           y, bw, 23, showEdges))  showEdges  = !showEdges;
  if (button("Model path", 16 + bw + 6,  y, bw, 23, showPath))   showPath   = !showPath;
  y += 26;
  if (button("OP wants",   16,           y, bw, 23, showArcDes)) showArcDes = !showArcDes;
  if (button("Wheels aim", 16 + bw + 6,  y, bw, 23, showArcAct)) showArcAct = !showArcAct;
  y += 26;
  if (button("Lead cars",  16,           y, bw, 23, showLeads))  showLeads  = !showLeads;
  if (button(showSky ? "Backdrop" : "Transparent", 16 + bw + 6, y, bw, 23, showSky)) showSky = !showSky;
  y += 26;
  if (button(sceneFlip ? "MIRRORED L↔R" : "Mirror L↔R", 16, y, PANEL_W - 32, 23, sceneFlip))
    sceneFlip = !sceneFlip;
  y += 30;

  fill(INK2); textFont(fReg); textSize(10.5);
  text("CAMERA", 16, y);
  y += 15;
  float cw = (PANEL_W - 32 - 12) / 5;
  String[] names = { "Low", "Chase", "Cockpit", "Top", "Side" };
  for (int i = 0; i < 5; i++) {
    if (button(names[i], 16 + i * (cw + 3), y, cw, 23, camPreset == i)) applyCamPreset(i);
  }
  y += 27;
  fill(INK2); textFont(fMono); textSize(9.5);
  text("drag the scene to orbit · wheel to zoom", 16, y);
  y += 20;

  boolean haveVid = videoWidget() != null;
  if (button(haveVid ? "Video inset — remove" : "+ Raw video inset", 16, y, PANEL_W - 32, 24, haveVid)) {
    if (haveVid) {
      for (int i = widgets.size() - 1; i >= 0; i--)
        if (widgets.get(i).type.equals(T_VIDEO)) widgets.remove(i);
      selected = -1;
    } else {
      addVisWidget(T_VIDEO, "video");
      if (videoExport == null) toast("Load the footage and it fills the inset");
    }
  }
  y += 28;
  fill(INK2); textFont(fMono); textSize(9.5);
  text("inset: drag · corner to scale · shift-wheel zooms", 16, y);
  y += 16;

  if (!sceneReady()) {
    fill(255, 170, 60); textFont(fReg); textSize(10.5);
    text(sceneNote.length() > 0 ? sceneNote : "no scene track", 16, y, PANEL_W - 32, 34);
    y += 34;
  }
  fill(INK2); textFont(fReg); textSize(10.5);
  text("HUD — click a signal to place it", 16, y);
  return y + 18;
}

// --------------------------------------------------------- mouse in 3D ------
void sceneOrbitStart() {
  orbiting = true;
  orbitX = mouseX; orbitY = mouseY;
  orbitYaw = camYaw; orbitPitch = camPitch;
}
void sceneOrbitDrag() {
  camYaw = orbitYaw + (mouseX - orbitX) * 0.008;
  camPitch = constrain(orbitPitch + (mouseY - orbitY) * 0.006, -0.25, 1.45);
  camPreset = -1;
}
void sceneZoom(float d) {
  camDist = constrain(camDist * (d > 0 ? 1.08 : 0.93), 2, 160);
  if (camPreset == 2) camPreset = -1;
}
