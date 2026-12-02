/* ============================================================
   Pomodoro Plant Timer — app state, navigation and timing.

   The visible design comes from the rendered design pages; this file
   only moves between screens, keeps state, and drives the few values
   that genuinely change. It never draws artwork.
   ============================================================ */

(() => {
  "use strict";

  const STORAGE_KEY = "vps3.pomodoro-plant";
  /* The printed countdown is five characters wide. 100 minutes and above
     needs a sixth, which on the Settings card would reach its edge, so the
     range stops at 99:59 to stay inside the design's own footprint. */
  const MIN_SECONDS = 1;
  const MAX_SECONDS = 99 * 60 + 59;

  /* ── Countdown glyphs ──────────────────────────────────── */

  /* The countdown is set from the digits sliced out of the supplied glyph
     strip, so what appears on screen is the design's own artwork.
     Advances are in strip points, the strip's own size, where the digit
     cap height is 117.33.

     Per-screen values were fitted against the printed string by
     tools/verify-glyphs.swift and pixel-checked against the design page.
     Residual coverage error, out of 255:
       active timer  6.0  (0.25% of pixels off by >48)
       Settings      8.7  (0.75%)
       Home         14.8  (1.17%)
     Home and Settings carry more because their glyphs are scaled down;
     the difference is confined to anti-aliased glyph edges. */
  const GLYPH_DIR = "assets/glyphs/";
  const ADVANCE_DIGIT = 79.84;
  const ADVANCE_COLON = 53.05;

  const COUNTDOWN = {
    "home-duration":     { cover: [120,  78, 330, 120], right: 436.670, baseline: 185.085, scale: 0.82469 },
    "settings-duration": { cover: [280, 145, 330, 115], right: 593.570, baseline: 249.996, scale: 0.82375, darkDx: -3 },
    "grow-duration":     { cover: [ 90, 135, 390, 135], right: 469.354, baseline: 261.000, scale: 1.00000 },
    /* Same placement as the active timer, but the cover stops at the
       modal's left edge (x 274, measured) so only the sliver the design
       leaves visible is drawn. The rest is clipped, not painted over. */
    "save-plant-duration": { cover: [90, 135, 184, 135], right: 469.354, baseline: 261.000, scale: 1.00000 }
  };

  let glyphMetrics = null;

  const advanceOf = ch => (ch === ":" ? ADVANCE_COLON : ADVANCE_DIGIT);

  async function loadGlyphs() {
    try {
      const res = await fetch(GLYPH_DIR + "metrics.json");
      const list = await res.json();
      glyphMetrics = {};
      for (const m of list) glyphMetrics[m.glyph] = m;
    } catch {
      glyphMetrics = null;   /* leave the printed value showing */
    }
    render();
  }

  /* Right-anchored: the seconds and the colon hold their printed
     position and only the minutes column moves as the value shortens,
     which keeps a ticking countdown still. */
  function renderCountdown(id, text) {
    const host = document.getElementById(id);
    const layout = COUNTDOWN[id];
    if (!host || !layout || !glyphMetrics) return;

    /* The dark Settings export sits 3 units left of the light one, so
       the cover and the glyphs follow whichever page is on screen. */
    const dx = (state.theme === "dark" && layout.darkDx) ? layout.darkDx : 0;
    const coverX = layout.cover[0] + dx;
    host.style.setProperty("--cx", coverX);
    host.style.setProperty("--cy", layout.cover[1]);
    host.style.setProperty("--cw", layout.cover[2]);
    host.style.setProperty("--ch", layout.cover[3]);

    const chars = [...text];
    const total = chars.reduce((sum, c) => sum + advanceOf(c), 0) * layout.scale;
    let centre = layout.right + dx - total + advanceOf(chars[0]) * layout.scale / 2;

    while (host.children.length > chars.length) host.lastElementChild.remove();
    while (host.children.length < chars.length) host.appendChild(document.createElement("span"));

    chars.forEach((ch, i) => {
      const m = glyphMetrics[ch];
      const cell = host.children[i];
      if (!m || !cell) return;
      const file = ch === ":" ? "digit-colon.png" : `digit-${ch}.png`;
      /* Absolute, because a url() inside a custom property resolves
         against the stylesheet that uses it, not the document — a
         relative path here would be looked for under css/. */
      const glyph = `url("${new URL(GLYPH_DIR + file, document.baseURI).href}")`;
      if (cell.style.getPropertyValue("--glyph") !== glyph) {
        cell.style.setProperty("--glyph", glyph);
      }
      const w = m.w * layout.scale;
      const h = m.h * layout.scale;
      const left = centre + m.offsetX * layout.scale - w / 2 - coverX;
      const top = layout.baseline - m.ascent * layout.scale - layout.cover[1];
      cell.style.left = `calc(var(--unit) * ${left.toFixed(3)})`;
      cell.style.top = `calc(var(--unit) * ${top.toFixed(3)})`;
      cell.style.width = `calc(var(--unit) * ${w.toFixed(3)})`;
      cell.style.height = `calc(var(--unit) * ${h.toFixed(3)})`;
      if (i + 1 < chars.length) {
        centre += (advanceOf(ch) + advanceOf(chars[i + 1])) / 2 * layout.scale;
      }
    });
  }

  /* The carousel's cycle, read off the three supplied frames: each one
     prints the previous plant on the left and the next on the right, so
     Sunflower -> bean -> Baby's-breath -> Sunflower holds across all of
     them. Rotating is a straight swap between those frames; no artwork
     is moved or composited. */
  const PLANTS = [
    { id: "sunflower",    name: "Sunflower" },
    { id: "bean",         name: "Bean" },
    { id: "babys-breath", name: "Baby's-breath" }
  ];

  const SELECT_FRAME = {
    light: {
      "sunflower":    "assets/screens/select-sunflower.png",
      "bean":         "assets/screens/select.png",
      "babys-breath": "assets/screens/select-babys-breath.png"
    },
    dark: {
      "sunflower":    "assets/screens/select-sunflower-dark.png",
      "bean":         "assets/screens/select-dark.png",
      "babys-breath": "assets/screens/select-babys-breath-dark.png"
    }
  };

  const defaultState = () => ({
    durationSeconds: 25 * 60,
    theme: "light",
    selectedPlant: "bean",
    session: null,
    garden: []
  });

  let migrated = false;
  let state = load();
  if (migrated) save();   // write the converted value back once

  function load() {
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      if (!raw) return defaultState();
      const saved = JSON.parse(raw);
      /* Settings used to hold whole minutes. Carry an existing value over
         rather than resetting someone's duration to the default. */
      if (saved.durationSeconds === undefined && typeof saved.durationMinutes === "number") {
        saved.durationSeconds = saved.durationMinutes * 60;
        migrated = true;
      }
      if ("durationMinutes" in saved) { delete saved.durationMinutes; migrated = true; }
      return Object.assign(defaultState(), saved);
    } catch {
      return defaultState();
    }
  }

  /* While Settings is open its edits are held here and nothing else sees
     them. save commits; Timer throws them away. */
  let draftSeconds = null;

  const configuredSeconds = () => (draftSeconds === null ? state.durationSeconds : draftSeconds);

  function save() {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
    } catch {
      /* private browsing or a full quota: the app still runs, it just
         will not remember anything after a reload. */
    }
  }

  /* ── Screens ───────────────────────────────────────────── */

  const screens = {};
  document.querySelectorAll(".screen").forEach(el => {
    screens[el.id.replace("screen-", "")] = el;
  });

  let current = "home";
  let settingsCameFrom = "home";

  function show(name) {
    if (!screens[name]) return;
    Object.entries(screens).forEach(([key, el]) => {
      const active = key === name;
      el.hidden = !active;
      el.classList.toggle("is-active", active);
    });
    current = name;
    render();
    const firstControl = screens[name].querySelector(".hit");
    if (firstControl && document.activeElement?.classList.contains("hit")) {
      firstControl.focus();
    }
  }

  /* ── Formatting ────────────────────────────────────────── */

  function formatClock(date) {
    let h = date.getHours();
    const m = String(date.getMinutes()).padStart(2, "0");
    const suffix = h >= 12 ? "pm" : "am";
    h = h % 12;
    if (h === 0) h = 12;
    return `${h}:${m} ${suffix}`;
  }

  function formatDuration(totalSeconds) {
    const s = Math.max(0, Math.ceil(totalSeconds));
    return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
  }

  /* ── Font gates ────────────────────────────────────────── */

  /* A live value is only painted once its real typeface is available.
     Until then the printed design stays on screen untouched, so no
     substitute font is ever shown. */
  /* The clock needs letters as well as digits, which the glyph strip does
     not supply, so it still depends on a real Inter being present. */
  const fontGates = { ui: false };

  async function checkFonts() {
    let ok = false;
    try {
      await document.fonts.load('500 20px "Inter"');
      ok = document.fonts.check('500 20px "Inter"');
    } catch {
      ok = false;
    }
    fontGates.ui = ok;
    if (ok) document.documentElement.setAttribute("data-font-ui", "ready");
    render();
  }

  function setOverlay(id, text, gate) {
    const el = document.getElementById(id);
    if (!el) return;
    el.textContent = text;
    el.setAttribute("data-live", fontGates[gate] ? "on" : "off");
  }

  /* ── Timer ─────────────────────────────────────────────── */

  let tickHandle = null;
  let doneHandle = null;
  let pendingMoreTime = false;
  const DONE_PAUSE_MS = 1500;

  function remainingSeconds() {
    if (!state.session || state.session.status !== "active") return null;
    return (state.session.endsAt - Date.now()) / 1000;
  }

  function startSession() {
    const durationSeconds = state.durationSeconds;
    const now = Date.now();
    state.session = {
      id: String(now),
      plantId: state.selectedPlant,
      startedAt: now,
      endsAt: now + durationSeconds * 1000,
      durationSeconds,
      status: "active",
      collected: false
    };
    save();
    show("grow");
    startTicking();
  }

  function endSession(status) {
    if (state.session) {
      state.session.status = status;
      if (status !== "active") state.session = null;
    }
    stopTicking();
    save();
  }

  /* One plant per session, whether it was finished or saved part-grown.
     The guard is what stops a second tap adding a duplicate. */
  function collectPlant({ completed }) {
    const session = state.session;
    if (!session || session.collected) return;
    const elapsed = (Date.now() - session.startedAt) / (session.durationSeconds * 1000);
    state.garden.push({
      id: String(Date.now()),
      plantId: session.plantId,
      sourceSessionId: session.id,
      progress: completed ? 1 : Math.max(0, Math.min(1, elapsed)),
      completed: Boolean(completed),
      collectedAt: Date.now()
    });
    session.collected = true;
    save();
  }

  function startTicking() {
    stopTicking();
    tickHandle = setInterval(() => {
      if (!state.session || state.session.status !== "active") { stopTicking(); return; }
      if (remainingSeconds() <= 0) { completeSession(); return; }
      render();
    }, 250);
  }

  function stopTicking() {
    if (tickHandle) { clearInterval(tickHandle); tickHandle = null; }
  }

  function completeSession() {
    stopTicking();
    if (!state.session) return;
    state.session.status = "completed";
    save();
    render();
    show("done");
    /* The design has two completion pages: L Done shows the finished
       plant on its own, L Done Opt adds the two actions. Holding the
       first briefly before the second is the one piece of timing the
       references do not specify. */
    clearTimeout(doneHandle);
    doneHandle = setTimeout(() => {
      if (current === "done") show("done-options");
    }, DONE_PAUSE_MS);
  }

  /* ── Render ────────────────────────────────────────────── */

  function render() {
    const clock = formatClock(new Date());
    ["home-clock", "select-clock", "garden-clock", "grow-clock",
     "done-clock", "done-options-clock"].forEach(id => setOverlay(id, clock, "ui"));

    /* Home shows what is committed; Settings shows the draft being edited.
       They are the same except while Settings is open with unsaved edits. */
    renderCountdown("home-duration", formatDuration(state.durationSeconds));
    renderCountdown("settings-duration", formatDuration(configuredSeconds()));

    const left = remainingSeconds();
    const running = formatDuration(left === null ? state.durationSeconds : left);
    renderCountdown("grow-duration", running);
    renderCountdown("save-plant-duration", running);

    const readout = document.getElementById("duration-readout");
    if (readout) {
      const total = configuredSeconds();
      const unsaved = draftSeconds !== null && draftSeconds !== state.durationSeconds;
      readout.textContent =
        `Focus duration ${Math.floor(total / 60)} minutes ${total % 60} seconds` +
        (unsaved ? ", not saved yet" : "");
    }

    const timerReadout = document.getElementById("timer-readout");
    if (timerReadout && left !== null) {
      timerReadout.textContent = `${formatDuration(left)} remaining`;
    }

    const garden = document.getElementById("garden-readout");
    if (garden) {
      if (state.garden.length === 0) {
        garden.textContent = "Your garden is empty. Finish a focus session to plant something.";
      } else {
        const counts = state.garden.reduce((acc, g) => {
          const name = (PLANTS.find(p => p.id === g.plantId) || {}).name || g.plantId;
          acc[name] = (acc[name] || 0) + 1;
          return acc;
        }, {});
        const grown = state.garden.filter(g => g.completed).length;
        garden.textContent =
          `${state.garden.length} plant${state.garden.length === 1 ? "" : "s"}: ` +
          Object.entries(counts).map(([name, n]) => `${n} ${name}`).join(", ") +
          `. ${grown} fully grown.`;
      }
    }

    const lightBtn = document.getElementById("theme-light");
    const darkBtn = document.getElementById("theme-dark");
    if (lightBtn) lightBtn.setAttribute("aria-pressed", String(state.theme === "light"));
    if (darkBtn) darkBtn.setAttribute("aria-pressed", String(state.theme === "dark"));
    document.documentElement.setAttribute("data-theme", state.theme);

    /* The frame on screen is the one whose centre card is the current
       plant; the cards either side follow from the cycle. */
    const index = PLANTS.findIndex(p => p.id === state.selectedPlant);
    const inSlot = {
      left:   PLANTS[(index - 1 + PLANTS.length) % PLANTS.length],
      centre: PLANTS[index],
      right:  PLANTS[(index + 1) % PLANTS.length]
    };

    const selectScreen = document.getElementById("screen-select");
    const frame = SELECT_FRAME[state.theme === "dark" ? "dark" : "light"][state.selectedPlant];
    if (selectScreen && frame) {
      const wanted = `url("${frame}")`;
      if (selectScreen.style.backgroundImage !== wanted) {
        selectScreen.style.backgroundImage = wanted;
      }
    }

    document.querySelectorAll("#screen-select [data-slot]").forEach(btn => {
      const label = btn.querySelector("[data-slot-label]");
      const plant = inSlot[btn.dataset.slot];
      if (!label || !plant) return;
      label.textContent = btn.dataset.slot === "centre"
        ? `${plant.name}, selected. Confirm and continue`
        : `Rotate to ${plant.name}`;
    });

    document.querySelectorAll("#screen-select [data-action^='carousel-']").forEach(btn => {
      const label = btn.querySelector(".sr-only");
      if (!label || btn.hasAttribute("data-slot")) return;
      const plant = btn.dataset.action === "carousel-prev" ? inSlot.left : inSlot.right;
      label.textContent = `Rotate to ${plant.name}`;
    });
  }

  /* ── Actions ───────────────────────────────────────────── */

  const actions = {
    "open-settings": () => {
      settingsCameFrom = current;
      draftSeconds = state.durationSeconds;
      show("settings");
    },

    "save-duration": () => {
      if (draftSeconds !== null) {
        state.durationSeconds = draftSeconds;
        save();
      }
      draftSeconds = null;
      show(settingsCameFrom);
    },

    "discard-duration": () => {
      draftSeconds = null;
      show(settingsCameFrom);
    },

    /* Plain arithmetic on the total, so taking a second off 25:00 gives
       24:59 rather than refusing at the column edge. */
    "minutes-up":   () => adjustDraft(60),
    "minutes-down": () => adjustDraft(-60),
    "seconds-up":   () => adjustDraft(1),
    "seconds-down": () => adjustDraft(-1),
    "open-select": () => show("select"),
    "open-garden": () => show("garden"),
    "back-home": () => { pendingMoreTime = false; show("home"); },

    "start": () => startSession(),

    /* The confirmation does not pause anything — the session keeps
       running underneath, and the dimmed sliver of countdown beside the
       modal keeps ticking with it. */
    "exit-session": () => show("save-plant"),
    "dismiss-confirm": () => show("grow"),

    "save-plant": () => {
      collectPlant({ completed: false });
      endSession("saved-early");
      show("home");
    },

    "discard-plant": () => {
      endSession("discarded");
      show("home");
    },

    "add-to-garden": () => {
      collectPlant({ completed: true });
      endSession("completed");
      show("home");
    },

    /* Straight to plant selection; the next choice starts a fresh
       session rather than returning home. */
    "more-time": () => {
      pendingMoreTime = true;
      endSession("completed");
      show("select");
    },


    /* The centre card is already the current plant, so confirming only
       decides where to go next. */
    "confirm-plant": () => {
      if (pendingMoreTime) {
        pendingMoreTime = false;
        startSession();
      } else {
        show("home");
      }
    },

    "carousel-prev": () => shiftSelection(-1),
    "carousel-next": () => shiftSelection(1),

    "theme-light": () => setTheme("light"),
    "theme-dark": () => setTheme("dark")
  };

  function adjustDraft(deltaSeconds) {
    if (draftSeconds === null) draftSeconds = state.durationSeconds;
    draftSeconds = Math.max(MIN_SECONDS, Math.min(MAX_SECONDS, draftSeconds + deltaSeconds));
    render();
  }

  function shiftSelection(delta) {
    const i = PLANTS.findIndex(p => p.id === state.selectedPlant);
    const next = PLANTS[(i + delta + PLANTS.length) % PLANTS.length];
    state.selectedPlant = next.id;
    save();
    render();
  }

  function setTheme(theme) {
    /* Recorded and persisted. No colour treatment is applied, because
       the reference set contains no dark-mode pages to match. */
    state.theme = theme;
    save();
    render();
  }

  document.addEventListener("click", event => {
    const btn = event.target.closest("[data-action]");
    if (!btn) return;
    const run = actions[btn.dataset.action];
    if (run) { event.preventDefault(); run(btn); }
  });

  document.addEventListener("keydown", event => {
    /* Escape leaves the confirmation the safe way: the session carries
       on rather than ending. */
    if (event.key === "Escape" && current === "save-plant") {
      event.preventDefault();
      show("grow");
      return;
    }
    if (current !== "select") return;
    if (event.key === "ArrowLeft")  { event.preventDefault(); shiftSelection(-1); }
    if (event.key === "ArrowRight") { event.preventDefault(); shiftSelection(1); }
  });

  /* ── Start-up ──────────────────────────────────────────── */

  /* A session that was running before a reload is restored from its
     deadline, so a backgrounded tab cannot drift or pause it. */
  if (state.session && state.session.status === "active") {
    if (remainingSeconds() > 0) {
      show("grow");
      startTicking();
    } else {
      /* The deadline passed while the app was closed, so the session is
         finished and waiting to be collected. Straight to the actions —
         the pause before them belongs to watching it finish. */
      state.session.status = "completed";
      save();
      show("done-options");
    }
  } else if (state.session && state.session.status === "completed" && !state.session.collected) {
    show("done-options");
  }

  /* Preloaded so rotating the carousel, and switching theme, swap
     frames without a flash. */
  Object.values(SELECT_FRAME).forEach(set => {
    Object.values(set).forEach(src => { new Image().src = src; });
  });

  setInterval(render, 1000);
  render();
  loadGlyphs();
  checkFonts();
})();
