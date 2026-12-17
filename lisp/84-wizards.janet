# Wizards that learn from the hardware instead of asking for numbers.

(defn start-monitor [m]
  (put st :monitor m)
  (reset-transient)
  (sync-engaged)
  (refresh-panes))

(defn stop-monitor []
  (put st :monitor nil)
  (sync-engaged)
  (refresh-panes))

(defn abandon-wizard
  "Its pane is no longer in front: give the controller back."
  [name]
  (when-let [m (st :monitor)]
    (when (= name (get m :pane))
      (when-let [f (get m :abandon)] (f))
      (stop-monitor))))

(add-hook :pane-hidden abandon-wizard)
(add-hook :pane-closed abandon-wizard)

(add-hook :sector
          (fn monitor-redraw [side sector]
            (when (st :monitor) (feedback :detent side) (refresh-panes))))

# ---- calibration

(var cal nil)
(def range-bins 12)
(def flicks-per-sector 3)

(defn mean [xs]
  (/ (sum xs) (length xs)))

(defn cal-flick-target
  "[side index nominal-angle] being sampled, or nil when finished."
  []
  (var found nil)
  (each side [:left :right]
    (def centers (get-in cal [side :nominal]))
    (eachp [i a] centers
      (when (< (length (get-in cal [side :samples i])) flicks-per-sector)
        (set found [side i a])
        (break)))
    (when found (break)))
  found)

(defn cal-rest []
  (put cal :step :rest)
  (put cal :hint "Let go of both sticks")
  (after 1800
         (fn []
           (when (and cal (= :rest (cal :step)))
             (def ax (st :axes))
             (if (or (> (vector-length (ax :lx) (ax :ly)) 0.3)
                     (> (vector-length (ax :rx) (ax :ry)) 0.3))
               (do
                 (put cal :error "A stick was deflected. Let go of both.")
                 (cal-rest))
               (do
                 (merge-into (cal :left) {:cx (ax :lx) :cy (ax :ly)})
                 (merge-into (cal :right) {:cx (ax :rx) :cy (ax :ry)})
                 (put cal :error nil)
                 (put cal :step :range)
                 (put cal :hint "Roll both sticks around the rim twice, then let go")
                 (feedback :commit)))
             (refresh-panes)))))

(defn cal-range [ax]
  (var done true)
  (var neutral true)
  (each side [:left :right]
    (def [_ _ xk yk] (stick-keys side))
    (def s (cal side))
    (def x (- (ax xk) (s :cx)))
    (def y (- (ax yk) (s :cy)))
    (def r (vector-length x y))
    (when (> r 0.2)
      (def bin (mod (math/round (/ (vector-angle x y) (/ 360 range-bins))) range-bins))
      (put (s :bins) bin (max r (in (s :bins) bin))))
    (unless (all |(>= $ 0.5) (s :bins)) (set done false))
    (when (> r 0.3) (set neutral false)))
  (when (and done neutral)
    (each side [:left :right]
      (def s (cal side))
      # A low percentile, so every direction can still reach full deflection.
      (def low (in (sort (array/slice (s :bins))) (div range-bins 4)))
      (put s :scale (clamp (* low 0.98) 0.2 2)))
    (put cal :step :flick)
    (put cal :hint "Flick where YOUR thumb thinks each direction is")
    (feedback :commit)
    (refresh-panes)))

(defn cal-flick [ax]
  (when-let [[side i nominal] (cal-flick-target)]
    (def [_ _ xk yk] (stick-keys side))
    (def s (cal side))
    (def x (/ (- (ax xk) (s :cx)) (s :scale)))
    (def y (/ (- (ax yk) (s :cy)) (s :scale)))
    (def r (vector-length x y))
    (cond
      (and (> r 0.55) (> r (get cal :peak 0)))
      (do
        (put cal :peak r)
        (put cal :peak-angle (vector-angle x y)))

      (and (< r 0.3) (cal :peak))
      (do
        (def angle (cal :peak-angle))
        (put cal :peak nil)
        (def tolerance (* 0.75 (/ 360 (length (s :nominal)))))
        (if (> (angle-distance angle nominal) tolerance)
          (do
            (put cal :error (string "That read as " (sector-name side angle) ". Try again."))
            (feedback :error side))
          (do
            (put cal :error nil)
            (array/push (get-in s [:samples i]) (signed-delta nominal angle))
            (feedback :commit side)))
        (unless (cal-flick-target)
          (put cal :step :done)
          (put cal :hint "Done. Save with A, or discard with B"))
        (refresh-panes)))))

(defn cal-cancel []
  (set cal nil)
  (stop-monitor))

(defn cal-stale?
  "Was a split changed after this run began?"
  []
  (truthy? (some (fn [side]
                   (def s (get-in config [:sticks side]))
                   (not (deep= (freeze (get-in cal [side :nominal]))
                               (freeze (even-centers (s :n) (s :rot))))))
                 [:left :right])))

(defn cal-save []
  (when (cal-stale?)
    (cal-cancel)
    (error "the split changed during calibration; run it again"))
  (def out @{})
  (each side [:left :right]
    (def s (cal side))
    (def centers
      (seq [i :range [0 (length (s :nominal))]]
        (def ds (get-in s [:samples i]))
        (round-to (norm-angle (+ (in (s :nominal) i) (if (empty? ds) 0 (mean ds)))) 0.1)))
    (put out side @{:cx (s :cx) :cy (s :cy) :scale (s :scale) :centers centers}))
  (change-config (fn [c] (each side [:left :right] (merge-into (get-in c [:sticks side]) (out side)))))
  (set cal nil)
  (stop-monitor)
  (toast "Calibration saved"))

(defn calibrate []
  (defn fresh [side]
    (def stick (get-in config [:sticks side]))
    (def nominal (even-centers (stick :n) (stick :rot)))
    @{:nominal nominal
      :samples (seq [_ :range [0 (length nominal)]] @[])
      :bins (array/new-filled range-bins 0)
      :cx 0 :cy 0 :scale 1})
  (set cal @{:left (fresh :left) :right (fresh :right)})
  (start-monitor
    @{:pane "calibrate"
      :abandon (fn [] (set cal nil))
      :axes (fn [t ax]
              (when cal
                (case (cal :step)
                  :range (cal-range ax)
                  :flick (cal-flick ax))))
      :button (fn [raw name down t]
                (when (and cal down)
                  (cond
                    (and (= name "a") (= :done (cal :step))) (cal-save)
                    (= name "b") (cal-cancel))))})
  (cal-rest)
  (open-pane "calibrate"))

(defn calibrate-view []
  (if-not cal
    [(txt "Measures rest position, range, and the angle your thumb really uses for each sector. About a minute.")
     (btn "Start calibration" calibrate)]
    (do
      (def w (screen :width))
      (def r (min 95 (- (/ w 4) 16)))
      (def ops @[])
      (def target (when (= :flick (cal :step)) (cal-flick-target)))
      (each [side cx] [[:left (+ r 4)] [:right (- w r 28)]]
        (def centers (get-in cal [side :nominal]))
        (eachp [i a] centers
          (def [start sweep] (sector-bounds centers i))
          (def wanted (and target (= side (in target 0)) (= i (in target 1))))
          (def got (length (get-in cal [side :samples i])))
          (array/push ops ["wedge" cx (+ r 4) (* r 0.4) r (+ start 1) (- sweep 2)
                           (color (if wanted :hot :wedge))])
          (def [tx ty] (polar cx (+ r 4) (* r 0.7) a))
          (array/push ops ["text" tx ty (if (pos? got) (string got) (arrow-of a)) (* r 0.2)
                           (color (if wanted :hot-text :text)) "center" true r]))
        (array/push ops ["dot" (string side) cx (+ r 4) (- r 8) (color side)]))
      [(txt (cal :hint) {:size 18 :bold true})
       (when target
         (def [side _ a] target)
         (txt (string "Flick " (sector-name side a) " " (arrow-of a)) {:size 18 :color :hot}))
       (when-let [e (cal :error)] (txt e {:color :error}))
       [:canvas {:h (+ 8 (* 2 r)) :vw (- w 24) :ops ops}]
       [:row {:gap 6}
        (when (= :done (cal :step)) (btn "Save (A)" cal-save {:weight 1}))
        (btn "Cancel (B)" cal-cancel {:weight 1})]])))

(define-pane "calibrate" "Calibrate sticks" calibrate-view)

# ---- button identification

(var last-press nil)
(def press-log @[])

(def nameable ["m1" "m2" "a" "b" "x" "y" "l1" "r1" "l2" "r2" "l3" "r3" "select" "start" "guide"])

(defn identify-buttons []
  (set last-press nil)
  (array/clear press-log)
  (start-monitor
    @{:pane "buttons"
      :button (fn [raw name down t]
                (when down
                  (set last-press [raw name])
                  (array/push press-log (string raw " → " (button-name name)))
                  (when (> (length press-log) 10) (array/remove press-log 0))
                  (refresh-panes)))}))

(defn rename-signal
  "Name a physical signal, unless that costs the input toggle or the palette."
  [raw name]
  (defn errors [] (length (filter |(= :error ($ :level)) (audit))))
  (def before (errors))
  (set-option [:aliases raw] name)
  (when (> (errors) before)
    (undo-config)
    (flash "Blocked: that button is the only way to the toggle or palette. Bind another chord to it first." :error)))

(defn buttons-view []
  [(txt "Press any button, including M1 and M2, to see what Android receives.")
   (txt (string "M1/M2 can only be named separately if they send something unique. "
                "If one is a clone (say of L3), you can rename that signal to M1.")
        {:size 12 :color :dim})
   (if (get-in st [:monitor :pane])
     (btn "Stop listening" stop-monitor {:bg :hot :color :hot-text})
     (btn "Listen" identify-buttons))
   (when last-press
     (def [raw name] last-press)
     [(txt (string raw "  is  " (button-name name)) {:size 20 :color :hot})
      (btn "Name this signal…"
           (fn []
             (stop-monitor)
             (read-choice
               (string raw " should be")
               (array/concat @[{:title "Default" :value :default}]
                             (map |{:title (button-name $) :value $} nameable))
               (fn [v] (rename-signal raw (when (not= v :default) v))))))])
   (map |(txt $ {:mono true :size 12 :color :dim}) (reverse press-log))
   (heading "Renamed")
   (seq [raw :in (sort (keys (config :aliases)))]
     [:row {:gap 6}
      (txt (string raw " → " (button-name (get-in config [:aliases raw]))) {:weight 1})
      (btn "Reset" |(set-option [:aliases raw] nil))])])

(define-pane "buttons" "Identify buttons" buttons-view)
