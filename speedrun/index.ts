// The speedrun timer, assembled.
//
// The game reports what happened and nothing more - a run started, a level was
// beaten, Bowser went down; see src/speedrun.h for the events and where they
// are raised. What any of it means for the clock is decided by the route being
// run, which is data: an ordered list of splits, each closed by one kind of
// event. Routes are recorded, saved, exported and imported as JSON, so a route
// and the personal best set on it move between machines as one file.
//
// This is the whole of what the page outside speedrun/ talks to.

import { CATEGORIES } from "./category.ts";
import { type GameEvent } from "./events.ts";
import { RunHistory } from "./history.ts";
import { type MovieHooks, SpeedrunManager } from "./manage.ts";
import { emptyRecord } from "./records.ts";
import { SpeedrunPanel } from "./panel.ts";
import { type Route } from "./route.ts";
import { SpeedrunStore } from "./store.ts";
import { SpeedrunTimer } from "./timer.ts";
import { stamp } from "./times.ts";

export { type GameEvent } from "./events.ts";
export { type MovieHooks } from "./manage.ts";
export { RunHistory } from "./history.ts";
export { type Route } from "./route.ts";

/** An entry in the route picker that is not a route: why there is not one. */
function placeholder(text: string): HTMLOptionElement {
  const option = document.createElement("option");

  option.value = "";
  option.textContent = text;
  option.disabled = true;
  return option;
}

export interface SpeedrunElements {
  /** The split panel beside the screen. */
  readonly panel: HTMLElement;
  /** The section that curates routes and times. */
  readonly manage: HTMLElement;
  /** Which route is being run, in the settings menu. */
  readonly routes: HTMLSelectElement;
  /** Whether the panel is read a world at a time, beside it. */
  readonly worlds: HTMLInputElement;
}

export class Speedrun {
  readonly #store: SpeedrunStore;
  readonly #history: RunHistory;
  readonly #panel: SpeedrunPanel;
  readonly #manager: SpeedrunManager;
  readonly #routes: HTMLSelectElement;
  readonly #worlds: HTMLInputElement;

  #timer: SpeedrunTimer;
  #recording = false;

  /**
   * The timer of a run that is being watched rather than played - a TAS movie
   * playing back - which the panel shows in place of #timer while there is
   * one; see exhibit().
   */
  #exhibit: SpeedrunTimer | null = null;

  /**
   * `history` is shared with practice mode rather than made here, so that the
   * one attempt it holds open is the same attempt whichever of the two is
   * reporting to it. `movies` puts the TAS movie picker in the routes section,
   * for the page to play what is chosen there.
   */
  constructor(
    elements: SpeedrunElements,
    history: RunHistory,
    movies: MovieHooks | null = null,
  ) {
    this.#store = new SpeedrunStore();
    this.#history = history;
    this.#panel = new SpeedrunPanel(elements.panel);
    this.#routes = elements.routes;
    this.#worlds = elements.worlds;

    this.#timer = this.#build();

    this.#manager = new SpeedrunManager(elements.manage, this.#store, history, {
      setRecording: (recording) => {
        this.#recording = recording;
        this.#timer.arm(recording);
        this.#draw();
      },
      changed: () => {
        // Not while a run is going: rebuilding would throw away the run in
        // progress, and the routes section is reachable during a game so that
        // a recording can be stopped from it.
        if (!this.#timer.running) this.#timer = this.#build();

        this.#fillRoutes();
        this.#manager.draw();
        this.#draw();
      },
      movies,
    });

    // How the run is read, which the timer is told rather than the panel: the
    // rows are the panel's, but the pace and the sum of best under them are
    // figures about a row, so there is one answer to which rows those are.
    // Nothing about the run changes - every split is still timed and still
    // recorded - so it can be switched between runs, or during one. The box is
    // set from what was stored rather than from the markup, so the choice
    // survives a reload the way the route does.
    this.#worlds.checked = this.#store.worldsOnly;

    this.#worlds.addEventListener("change", () => {
      this.#store.worldsOnly = this.#worlds.checked;
      this.#timer.worldsOnly = this.#worlds.checked;
      if (this.#exhibit) this.#exhibit.worldsOnly = this.#worlds.checked;
      this.#draw();
    });

    this.#routes.addEventListener("change", () => {
      this.#store.select(this.#routes.value);
      this.#timer = this.#build();
      this.#manager.draw();
      this.#draw();
    });

    this.#fillRoutes();
    this.#draw();
  }

  /**
   * A timer for whichever route is selected, with that route's times.
   *
   * There may be no route: the game ships none, so until one is recorded or
   * imported the timer has a clock and nothing to split on. It is still built,
   * because recording a route is done by a run that is being timed - and it is
   * built for the selected category either way, which is what such a recording
   * is written for.
   */
  #build(): SpeedrunTimer {
    const route = this.#store.selected;
    const timer = new SpeedrunTimer(
      this.#store.category.id,
      route,
      route === null ? emptyRecord("") : this.#store.recordFor(route.id),
      () => this.#onTimerChanged(),
    );

    timer.worldsOnly = this.#store.worldsOnly;
    timer.arm(this.#recording);
    return timer;
  }

  #onTimerChanged(): void {
    this.#draw();

    if (!this.#timer.settled) return;

    // Read before a recording is taken, which lets go of the splits the run
    // is written against. A run whose history is already closed - there is
    // only ever the one stop per run - makes this a no-op.
    const run = this.#timer.run;

    // A run that has stopped has either set times worth keeping or written a
    // route worth saving, and neither is the timer's to store.
    if (this.#timer.recordedRun) {
      // Recorded for whichever category is selected - the player said what they
      // were attempting before they started - and filed elsewhere only if the
      // run turned out not to obey it.
      const recorded = this.#timer.takeRecording(
        `Recorded ${stamp().toPlainDate().toLocaleString()}`,
      );

      this.#history.end(run, recorded?.route.id);

      if (recorded === null) {
        this.#manager.recordingEmpty();
      } else {
        this.#manager.recorded(recorded.route, recorded.record);
      }
      return;
    }

    this.#history.end(run);

    // Times set with no route selected belong to no route, so there is nowhere
    // to write them down; the run was a clock and nothing more.
    if (this.#timer.route !== null) this.#store.putRecord(this.#timer.record);
  }

  /**
   * The route picker: every route there is, under the category it is run for.
   *
   * All the categories rather than only the selected one, so that the picker
   * beside "Start game" is the whole of the choice - picking a route here picks
   * the rules with it, and the routes section does not have to be visited to
   * change what is being run.
   */
  #fillRoutes(): void {
    // Nothing recorded or imported yet. An empty picker offers no explanation
    // for being empty, so it says what is missing instead.
    if (this.#store.routes.length === 0) {
      this.#routes.replaceChildren(placeholder("No routes yet"));
      this.#routes.selectedIndex = 0;
      return;
    }

    // A category with nothing in it is left out rather than shown empty: it is
    // in the routes section, which is where it can be recorded into.
    const groups: (HTMLOptGroupElement | HTMLOptionElement)[] =
      CATEGORIES.flatMap((one) => {
        const routes = this.#store.routesIn(one.id);
        if (routes.length === 0) return [];

        const group = document.createElement("optgroup");
        group.label = one.name;
        group.append(
          ...routes.map((route) => {
            const option = document.createElement("option");

            option.value = route.id;
            option.textContent = route.name;
            return option;
          }),
        );

        return [group];
      });

    const selected = this.#store.selected;

    // The selected category is empty while others are not, so there is nothing
    // to be running. Said rather than left blank: an unset picker with routes
    // in it reads as a picker that failed to load one.
    if (selected === null) {
      groups.unshift(placeholder(`No ${this.#store.category.name} routes yet`));
    }

    this.#routes.replaceChildren(...groups);

    // Index rather than value for the placeholder: it is disabled, and a
    // browser will not settle on a disabled option by itself - the picker would
    // sit there blank, saying nothing at all where the whole point of the entry
    // is to say why there is nothing to pick.
    if (selected === null) {
      this.#routes.selectedIndex = 0;
    } else {
      this.#routes.value = selected.id;
    }
  }

  #draw(): void {
    const exhibit = this.#exhibit;
    if (exhibit === null) this.#panel.draw(this.#timer.view());
    else this.#panel.draw(exhibit.view(), true);
  }

  /**
   * Times a run nobody is playing: a TAS movie playing back, against the
   * selected route, for the panel to show beside it. Hands back the
   * Module.onSpeedrunEvent hook for that game.
   *
   * Timed exactly as a run is, and kept nowhere. Nothing reaches the run
   * history, the route's record is not written - its best run and golds are
   * the player's, and a movie is not the player - and a recording armed in
   * the routes section is left for the next run the player plays. The timer
   * the player's own runs go to is left as it was, behind this one.
   *
   * The times stay on the panel once the game is over, as a run's do, until
   * endExhibit() or the next exhibit() takes them off.
   */
  exhibit(): (event: GameEvent) => boolean {
    this.endExhibit();

    const route = this.#store.selected;
    const timer = new SpeedrunTimer(
      this.#store.category.id,
      route,
      route === null ? emptyRecord("") : this.#store.recordFor(route.id),
      () => this.#draw(),
    );

    timer.worldsOnly = this.#store.worldsOnly;
    // The player's sum of best, held still: the movie's segments are not theirs.
    timer.liveSumOfBest = false;
    this.#exhibit = timer;
    this.#draw();

    // Never true: only a recording stops the game, and this is never one.
    return (event) => {
      timer.handle(event);
      return false;
    };
  }

  /** Lets go of the movie chosen in the routes section, if there is one. */
  forgetMovie(): void {
    this.#manager.forgetMovie();
  }

  /** The panel goes back to the player's own timer. */
  endExhibit(): void {
    const timer = this.#exhibit;
    if (timer === null) return;

    // Stopped, so its clock does not go on ticking where nobody can see it:
    // a movie can end, or be left, with the run it was playing still going.
    timer.handle({ kind: "run-abandoned" });
    this.#exhibit = null;
    this.#draw();
  }

  /**
   * The Module.onSpeedrunEvent hook: one event from the game.
   *
   * Answers true when the game should stop where it stands, which is only ever
   * a recording that has just written the last split its category has. The
   * panel is showing a finished route at that point and the game is not part of
   * the run any more, so it is ended rather than left running with the player
   * holding the keys; the game unwinds out of the level and the page takes its
   * keyboard back. Anything else is answered false and the game plays on.
   *
   * The timer is held across the call rather than read back off the field
   * afterwards: saving the route it just recorded rebuilds the timer, and it is
   * the one that did the recording that knows how it ended.
   */
  handle(event: GameEvent): boolean {
    const timer = this.#timer;

    // Into the history before the timer, because the event that finishes a
    // run is the one that closes its attempt, and it closes it from inside
    // timer.handle(). The attempt starts with the run, against what the timer
    // was built for: a game started from a save is not a run and is not kept.
    if (event.kind === "run-started") {
      this.#history.begin("run", {
        category: timer.category.id,
        route: timer.recording ? null : (timer.route?.id ?? null),
        recording: timer.recording,
      });
    }

    this.#history.note(event);
    timer.handle(event);

    if (timer.running) this.#history.progress(timer.run);

    return timer.completedRecording;
  }

  get selected(): Route | null {
    return this.#store.selected;
  }
}
