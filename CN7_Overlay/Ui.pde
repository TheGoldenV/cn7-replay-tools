/* Panels, buttons, and all mouse handling. Immediate-mode: a button both draws
   itself and reports whether it was clicked this frame.                        */

String[] TAB_NAMES = { "Stats", "Visualisation", "3D" };
float listScroll = 0;
boolean clickPending = false;
boolean scrubbing = false;
boolean inModal = false;        // true only while a dialog is drawing itself
String visAddType = "row";      // which graphic a clicked signal becomes (T_ROW)

String expandedKey = "";        // the one signal row showing its options

/* clickable regions rebuilt every frame while the panel draws */
class Zone {
  float x, y, w, h; String kind, key;
  Zone(float x, float y, float w, float h, String kind, String key) {
    this.x = x; this.y = y; this.w = w; this.h = h; this.kind = kind; this.key = key;
  }
}
ArrayList<Zone> zones = new ArrayList<Zone>();
void zone(float x, float y, float w, float h, String kind, String key) {
  zones.add(new Zone(x, y, w, h, kind, key));
}
Zone zoneAt(float mx, float my) {
  for (int i = zones.size() - 1; i >= 0; i--) {
    Zone z = zones.get(i);
    if (mx >= z.x && mx <= z.x + z.w && my >= z.y && my <= z.y + z.h) return z;
  }
  return null;
}
float listTop = 92;

boolean button(String label, float x, float y, float w, float h, boolean active) {
  boolean over = mouseX >= x && mouseX <= x + w && mouseY >= y && mouseY <= y + h;
  noStroke();
  fill(active ? ACCENT : (over ? PANEL2 : PANEL));
  rect(x, y, w, h, 7);
  if (!active) { noFill(); stroke(LINE); rect(x, y, w, h, 7); noStroke(); }
  fill(active ? color(22, 16, 8) : INK);
  textFont(fReg); textSize(12.5); textAlign(CENTER, CENTER);
  text(label, x + w / 2, y + h / 2 - 1);
  textAlign(LEFT, TOP);
  boolean reachable = inModal || !anyModal();
  if (over && clickPending && reachable) { clickPending = false; return true; }
  return false;
}

// ------------------------------------------------------------ signal panel --
void drawSignalPanel() {
  noStroke(); fill(PANEL);
  rect(0, 0, PANEL_W, height);
  stroke(LINE); line(PANEL_W, 0, PANEL_W, height); noStroke();

  fill(INK); textFont(fBold); textSize(16); textAlign(LEFT, TOP);
  text("SIGNALS", 16, 14);
  fill(INK2); textFont(fMono); textSize(10);
  text(segName, 16, 34);

  // ---- tabs ----
  if (button("Stats", 16, 52, 70, 26, mode == 0) && mode != 0) setMode(0);
  if (button("Visualisation", 92, 52, 128, 26, mode == 1) && mode != 1) setMode(1);
  if (button("3D", 226, 52, 58, 26, mode == 2) && mode != 2) setMode(2);

  listTop = 92;

  if (mode == 1) {
    // what a clicked signal turns into
    fill(INK2); textFont(fReg); textSize(10.5);
    text("ADD SIGNALS AS", 16, 86);
    float bx = 16, bw = (PANEL_W - 32 - 9) / 4;
    if (button("Row",  bx, 100, bw, 24, visAddType.equals(T_ROW)))  visAddType = T_ROW;
    if (button("Bar",  bx + (bw + 3), 100, bw, 24, visAddType.equals(T_BAR)))  visAddType = T_BAR;
    if (button("Tile", bx + (bw + 3) * 2, 100, bw, 24, visAddType.equals(T_TILE))) visAddType = T_TILE;
    if (button("Chip", bx + (bw + 3) * 3, 100, bw, 24, visAddType.equals(T_CHIP))) visAddType = T_CHIP;

    boolean haveWheel = false;
    for (Widget w : widgets) if (w.type.equals(T_WHEEL)) haveWheel = true;
    if (button(haveWheel ? "Steering wheel — remove" : "+ Steering wheel + torque arcs",
               16, 130, PANEL_W - 32, 26, haveWheel)) {
      if (haveWheel) {
        for (int i = widgets.size() - 1; i >= 0; i--)
          if (widgets.get(i).type.equals(T_WHEEL)) widgets.remove(i);
        selected = -1;
      } else addVisWidget(T_WHEEL, "steeringAngleDeg");
    }
    listTop = 166;
  }
  if (mode == 2) listTop = drawScenePanel();

  float bottom = height - 12;
  zones.clear();

  if (telem == null) {
    fill(INK2); textFont(fReg); textSize(12.5);
    text("Load an rlog or CSV\nto list its signals.", 16, listTop + 8);
    return;
  }

  float y = listTop - listScroll;
  String group = "";
  for (Sig s : sigs) {
    if (!s.group.equals(group)) {
      group = s.group;
      if (y > listTop - 20 && y < bottom) {
        fill(120, 130, 148); textFont(fReg); textSize(10);
        text(group.toUpperCase(), 16, y + 9);
      }
      y += 26;
    }
    boolean rowOpen = expandedKey.equals(s.key);

    if (y > listTop - 24 && y < bottom) {
      boolean on = hasWidget(s.key);
      boolean over = mouseX < PANEL_W - 30 && mouseY >= y && mouseY < y + 26 && mouseY > listTop - 4;
      if (over) { noStroke(); fill(PANEL2); rect(6, y - 2, PANEL_W - 12, 26, 6); }

      noStroke(); fill(on ? ACCENT : color(60, 70, 86));
      rect(16, y + 5, 13, 13, 3);
      if (on) { stroke(22, 16, 8); strokeWeight(2); line(19, y + 11, 21.5, y + 14); line(21.5, y + 14, 26, y + 8); noStroke(); }

      fill(INK); textFont(fReg); textSize(12.5); textAlign(LEFT, TOP);
      text(s.label, 38, y + 3);
      fill(INK2); textFont(fMono); textSize(9.5);
      text(s.key, 38, y + 16);

      // live value, already carrying any inversion
      fill(colorOf(s, idx)); textFont(fMono); textSize(10.5); textAlign(RIGHT, TOP);
      String lv = valueOf(s, idx);
      if (s.kind == NUM && s.unit.length() > 0) lv += " " + s.unit;
      text(lv, PANEL_W - 34, y + 3);
      if (inverted(s)) {
        fill(ACCENT); textFont(fMono); textSize(9);
        text("INVERTED", PANEL_W - 34, y + 16);
      }

      // the expander — numeric channels only, nothing to invert on text or flags
      if (s.kind == NUM) {
        fill(rowOpen ? ACCENT : INK2); textFont(fReg); textSize(11); textAlign(CENTER, CENTER);
        text(rowOpen ? "\u25BC" : "\u25B6", PANEL_W - 17, y + 13);
        zone(PANEL_W - 30, y, 30, 26, "expand", s.key);
      }
      textAlign(LEFT, TOP);
      zone(0, y, PANEL_W - 30, 26, "toggle", s.key);
    }
    y += 26;

    if (rowOpen && s.kind == NUM) {
      if (y > listTop - 24 && y < bottom) {
        noStroke(); fill(PANEL2); rect(30, y - 2, PANEL_W - 42, 26, 6);
        boolean sInv = inverted(s);
        fill(sInv ? ACCENT : color(60, 70, 86));
        rect(42, y + 5, 13, 13, 3);
        if (sInv) { stroke(22, 16, 8); strokeWeight(2); line(45, y + 11, 47.5, y + 14); line(47.5, y + 14, 52, y + 8); noStroke(); }
        fill(INK); textFont(fReg); textSize(11.5); textAlign(LEFT, CENTER);
        text("inverse data — this tab only", 64, y + 11);
        fill(INK2); textFont(fMono); textSize(9);
        textAlign(RIGHT, CENTER);
        text(sInv ? "-x" : "x", PANEL_W - 20, y + 11);
        textAlign(LEFT, TOP);
        zone(30, y, PANEL_W - 42, 26, "invert", s.key);
      }
      y += 26;
    }
  }
  listMaxScroll = max(0, (y + listScroll) - bottom + 20);
}
float listMaxScroll = 0;

// -------------------------------------------------------------- bottom bar --
void drawBottomBar() {
  float by = height - BOTTOM_H;
  noStroke(); fill(PANEL);
  rect(PANEL_W + 1, by, width - PANEL_W, BOTTOM_H);
  stroke(LINE); line(PANEL_W, by, width, by); noStroke();

  float x = PANEL_W + 16, y = by + 14;
  if (button("Load video", x, y, 104, 30, false)) pickVideo();
  x += 112;
  if (button("Load rlog / CSV", x, y, 118, 30, false)) pickTelemetry();
  x += 126;
  if (button("Load layout", x, y, 100, 30, false)) pickLayout();
  x += 108;
  if (button("Save layout", x, y, 100, 30, false)) saveLayoutAs();
  x += 108;
  if (button(exporting ? "Exporting…" : "Export video", x, y, 112, 30, exporting)) { if (!exporting) openExportDialog(); }
  x += 120;
  if (button("Reset tab", x, y, 90, 30, false)) { if (mode == 0) defaultLayout(); else defaultVisLayout(); }
  x += 98;
  if (button("Setup", x, y, 74, 30, false)) openSetup();

  // transport
  y = by + 58;
  x = PANEL_W + 16;
  if (button(playing ? "| |" : "▶", x, y, 44, 30, playing)) togglePlay();
  x += 52;
  if (button("< |", x, y, 42, 30, false)) { playing = false; setFrame(idx - 1); }
  x += 50;
  if (button("| >", x, y, 42, 30, false)) { playing = false; setFrame(idx + 1); }
  x += 58;

  float sw = width - x - 210;
  scrubX = x; scrubY = y + 11; scrubW = sw;
  noStroke(); fill(PANEL2); rect(x, y + 11, sw, 8, 4);
  if (nRows > 0) {
    for (int i = 0; i < sw; i++) {
      int r = floor(map(i, 0, sw, 0, nRows));
      Sig who = sigByKey("whoDrivesLong");
      color c = C_IDLE;
      if (who != null) {
        String v = valueOf(who, r);
        c = v.startsWith("DRIVER-BRAKE") ? C_BRK
          : v.startsWith("DRIVER") ? C_DRV
          : v.startsWith("OP") ? C_OP : C_IDLE;
      }
      stroke(c); line(x + i, y + 11, x + i, y + 19);
    }
    noStroke();
    float px = x + map(idx, 0, max(1, nRows - 1), 0, sw);
    fill(INK); rect(px - 1.5, y + 6, 3, 18, 2);
  }

  fill(INK2); textFont(fMono); textSize(11.5); textAlign(RIGHT, CENTER);
  String tt = nRows > 0 ? nf(idx / fps, 0, 2) + "s / " + nf(nRows / fps, 0, 1) + "s   f" + idx : "—";
  text(tt, width - 16, y + 15);
  textAlign(LEFT, TOP);
}
float scrubX, scrubY, scrubW;

// --------------------------------------------------------------- inspector --
void drawInspector() {
  if (selected < 0 || selected >= widgets.size()) return;
  Widget w = widgets.get(selected);
  Sig s = sigByKey(w.key);

  boolean isBar = w.type.equals(T_BAR);
  boolean isVid = w.type.equals(T_VIDEO);
  float pw = 268, ph = (isBar || isVid) ? 150 : 116;
  float px = width - pw - 18, py = height - BOTTOM_H - ph - 14;
  noStroke(); fill(PANEL); rect(px, py, pw, ph, 9);
  noFill(); stroke(LINE); rect(px, py, pw, ph, 9); noStroke();

  fill(INK); textFont(fBold); textSize(14); textAlign(LEFT, TOP);
  text(w.type.equals(T_WHEEL) ? "Steering wheel"
       : isVid ? "Raw video inset"
       : (s == null ? w.key : s.label), px + 13, py + 11);
  fill(INK2); textFont(fMono); textSize(10);
  text(w.type + "   size " + nf(w.size * 100, 0, 1) + "%   x " + nf(w.x * 100, 0, 1) + "  y " + nf(w.y * 100, 0, 1),
       px + 13, py + 30);

  float bx = px + 13, by = py + 48;
  if (button("A-", bx, by, 34, 26, false)) w.size /= 1.1;
  if (button("A+", bx + 38, by, 34, 26, false)) w.size *= 1.1;
  if (isVid) {
    if (button("zoom -", bx + 78, by, 74, 26, false)) { w.zoom = max(1, w.zoom / 1.2); clampPan(w); }
    if (button("zoom +", bx + 158, by, 74, 26, false)) { w.zoom = min(8, w.zoom * 1.2); clampPan(w); }
  } else if (w.type.equals(T_TEXT)) {
    if (button(w.showLabel ? "label on" : "label off", bx + 78, by, 74, 26, w.showLabel)) w.showLabel = !w.showLabel;
    if (button(w.chip ? "plate" : "no plate", bx + 158, by, 74, 26, w.chip)) w.chip = !w.chip;
  } else if (!w.type.equals(T_WHEEL)) {
    if (button(w.showUnit ? "unit on" : "unit off", bx + 78, by, 74, 26, w.showUnit)) w.showUnit = !w.showUnit;
  }

  by += 32;
  if (isVid) {
    fill(INK2); textFont(fReg); textSize(11); text("zoom", bx, by + 7);
    fill(INK); textFont(fMono); textSize(11);
    text(nf(w.zoom, 0, 2) + "x" + (w.zoom > 1.001 ? "   shift-drag to pan" : ""), bx + 44, by + 7);
    if (button("reset", px + pw - 146, by, 64, 22, false)) { w.zoom = 1; w.panX = 0; w.panY = 0; }
    if (button("remove", px + pw - 72, by, 60, 22, false)) { widgets.remove(selected); selected = -1; return; }
    by += 32;
    fill(INK2); textFont(fReg); textSize(11);
    text("the footage as shot — no readouts from the other tabs", bx, by + 4, pw - 30, 30);
    return;
  }
  fill(INK2); textFont(fReg); textSize(11); text("colour", bx, by + 7);
  float cx = bx + 44;
  for (int i = 0; i < PALETTE.length; i++) {
    boolean over = mouseX >= cx && mouseX <= cx + 22 && mouseY >= by && mouseY <= by + 22;
    noStroke();
    if (i == 0) {
      fill(C_OP);  rect(cx, by, 7, 22, 3);
      fill(C_DRV); rect(cx + 7, by, 8, 22);
      fill(C_BRK); rect(cx + 15, by, 7, 22, 3);
    } else { fill(PALETTE[i]); rect(cx, by, 22, 22, 4); }
    if (w.colorMode == i) { noFill(); stroke(INK); strokeWeight(2); rect(cx - 2, by - 2, 26, 26, 5); noStroke(); }
    if (over && clickPending && !anyModal()) { clickPending = false; w.colorMode = i; }
    cx += 28;
  }
  if (button("remove", px + pw - 72, by, 60, 22, false)) { widgets.remove(selected); selected = -1; return; }

  if (isBar) {
    by += 32;
    fill(INK2); textFont(fReg); textSize(11);
    text("range", bx, by + 7);
    fill(INK); textFont(fMono); textSize(11);
    text(nf(w.lo, 0, 1) + " … " + nf(w.hi, 0, 1), bx + 44, by + 7);
    if (button("lo-", px + pw - 178, by, 38, 22, false)) w.lo -= max(1, abs(w.hi - w.lo) * 0.1);
    if (button("lo+", px + pw - 136, by, 38, 22, false)) w.lo += max(1, abs(w.hi - w.lo) * 0.1);
    if (button("hi-", px + pw - 94, by, 38, 22, false))  w.hi -= max(1, abs(w.hi - w.lo) * 0.1);
    if (button("hi+", px + pw - 52, by, 38, 22, false))  w.hi += max(1, abs(w.hi - w.lo) * 0.1);
  }
}

// ------------------------------------------------------------------- mouse --
void mousePressed() {
  if (mouseButton != LEFT) return;
  if (anyModal()) { clickPending = true; return; }   // only the dialog sees it

  // 1. signal list — zones handle rows, expanders and the inverse checkbox
  if (mouseX < PANEL_W) {
    Zone z = zoneAt(mouseX, mouseY);
    if (z != null) {
      if (z.kind.equals("toggle")) toggleWidget(z.key);
      else if (z.kind.equals("expand")) expandedKey = expandedKey.equals(z.key) ? "" : z.key;
      else if (z.kind.equals("invert")) {
        Sig sg = sigByKey(z.key);
        if (sg != null) {
          int m = constrain(mode, 0, 2);
          sg.inv[m] = !sg.inv[m];
          toast(sg.label + (sg.inv[m] ? " inverted in " : " back to normal in ") + TAB_NAMES[m]);
        }
      }
      return;
    }
    clickPending = true;
    return;
  }
  // 2. scrub bar
  if (nRows > 0 && mouseY >= scrubY - 8 && mouseY <= scrubY + 16 && mouseX >= scrubX && mouseX <= scrubX + scrubW) {
    scrubbing = true; playing = false;
    setFrame(round(map(mouseX, scrubX, scrubX + scrubW, 0, nRows - 1)));
    return;
  }
  // 3. readouts on the frame
  if (selected >= 0 && selected < widgets.size() && overHandle(widgets.get(selected), mouseX, mouseY)) {
    dragMode = 2;
    dragStartSize = widgets.get(selected).size;
    dragStartY = mouseY;
    return;
  }
  int hit = widgetAt(mouseX, mouseY);
  if (hit >= 0) {
    selected = hit;
    Widget w = widgets.get(hit);
    if (w.type.equals(T_VIDEO) && shiftHeld() && w.zoom > 1.001) {
      dragMode = 4;                       // slide the crop inside the inset
      panStartX = mouseX; panStartY = mouseY;
      panStartPX = w.panX; panStartPY = w.panY;
      return;
    }
    dragMode = 1;
    dragOffX = mouseX - w.bx;
    dragOffY = mouseY - w.by;
    return;
  }
  if (mouseX > vx && mouseX < vx + vw && mouseY > vy && mouseY < vy + vh) {
    selected = -1;
    if (mode == 2) { dragMode = 3; sceneOrbitStart(); return; }
  }
  clickPending = true;
}

void mouseDragged() {
  if (scrubbing && nRows > 0) {
    setFrame(round(map(mouseX, scrubX, scrubX + scrubW, 0, nRows - 1)));
    return;
  }
  if (dragMode == 3) { sceneOrbitDrag(); return; }
  if (dragMode == 4 && selected >= 0 && selected < widgets.size()) {
    Widget w = widgets.get(selected);
    w.panX = panStartPX - (mouseX - panStartX) / max(1, w.bw) / w.zoom;
    w.panY = panStartPY - (mouseY - panStartY) / max(1, w.bh) / w.zoom;
    clampPan(w);
    return;
  }
  if (dragMode == 0 || selected < 0 || selected >= widgets.size()) return;
  Widget w = widgets.get(selected);
  if (dragMode == 1) {
    w.x = constrain((mouseX - dragOffX - vx) / vw, -0.02, 0.99);
    w.y = constrain((mouseY - dragOffY - vy) / vh, -0.02, 0.99);
  } else if (dragMode == 2) {
    w.size = constrain(dragStartSize + (mouseY - dragStartY) / vh * 0.55, 0.010, 0.6);
  }
}

void mouseReleased() {
  dragMode = 0;
  scrubbing = false;
  orbiting = false;
}

void mouseWheel(MouseEvent e) {
  float d = e.getCount();
  boolean overSelected = selected >= 0 && selected < widgets.size()
                         && widgetAt(mouseX, mouseY) == selected;
  if (mouseX < PANEL_W) {
    listScroll = constrain(listScroll + d * 28, 0, listMaxScroll);
  } else if (mode == 2 && !overSelected) {
    sceneZoom(d);                      // in 3D the wheel is the camera's zoom
  } else if (selected >= 0 && selected < widgets.size()) {
    Widget w = widgets.get(selected);
    if (w.type.equals(T_VIDEO) && shiftHeld()) {     // shift zooms the picture
      w.zoom = constrain(w.zoom * (d > 0 ? 0.92 : 1.09), 1, 8);
      clampPan(w);
    } else {
      w.size = constrain(w.size * (d > 0 ? 0.94 : 1.06), 0.010, 1.2);
    }
  }
}

boolean shiftHeld() { return keyPressed && keyCode == SHIFT; }

/* keep the crop window inside the frame */
void clampPan(Widget w) {
  float lim = 0.5 - 0.5 / w.zoom;
  w.panX = constrain(w.panX, -lim, lim);
  w.panY = constrain(w.panY, -lim, lim);
}
