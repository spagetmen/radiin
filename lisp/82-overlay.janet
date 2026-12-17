# Which-key for thumbs.
#
# Idle:             each wedge previews the keys reachable from that sector.
# One stick held:   its sector lights up with its row, and every wedge of the
#                   OTHER stick shows exactly what completing the chord gives.
# Buttons held:     everything relabels for that layer or modifier.

(def screen @{:width 411 :height 900 :landscape false})

(def hint-buttons ["a" "b" "x" "y" "l1" "r1" "l2" "r2" "l3" "r3" "select" "start"])

(defn layout-style []
  (get-in config [:overlay (if (screen :landscape) :landscape :portrait)]))

(defn shown-title
  "Label for a resolved chord, with the modifiers that would apply."
  [r]
  (when r
    (action-title (r :action) (active-mods (r :mods)))))

(defn wedge-title
  "Like shown-title, but the chips already name the modifiers: keep wedges to the key."
  [r]
  (when r
    (def a (r :action))
    (def mods (active-mods (r :mods)))
    (if (= :text (first a))
      (action-title a (filter |(= :shift $) mods))
      (action-title a mods))))

(defn pair-result [side mine theirs]
  (if (= side :left)
    (resolve-here (held-list) mine theirs)
    (resolve-here (held-list) theirs mine)))

(defn single-result [side i]
  (def ls (when (= side :left) i))
  (def rs (when (= side :right) i))
  (when-let [[action] (lookup (current-map) (chord-id (held-list) ls rs))]
    @{:action action :mods @[]}))

(defn row-preview
  "What sector i of side can lead to: [line1 line2]."
  [side i]
  (if-let [r (single-result side i)]
    [(wedge-title r) ""]
    (do
      (def n (get-in config [:sticks (if (= side :left) :right :left) :n]))
      (def short @[])
      (var long-title nil)
      (def m (when (= side :right) (mirroring config)))
      (for step 0 n
        # Right wedges follow the reflection, so mirrored groups spell the same.
        (def j (if m (in (last m) step) step))
        (when-let [title (wedge-title (pair-result side i j))]
          (if (= 1 (length (glyphs title)))
            (array/push short title)
            (unless long-title (set long-title title)))))
      (cond
        (empty? short) [(if long-title (string long-title "…") "") ""]
        (<= (length short) 4) [(string/join short) ""]
        (let [half (math/ceil (/ (length short) 2))]
          [(string/join (array/slice short 0 half))
           (string/join (array/slice short half))])))))

(defn stick-visual
  "Canvas ops for one thumb."
  [side cx cy r]
  (def ops @[])
  (def centers (centers-of (get-in config [:sticks side])))
  (def n (length centers))
  (def masked (mask-secure?))
  (def [k] (stick-keys side))
  (def [other-k] (stick-keys (if (= side :left) :right :left)))
  (def mine (unless masked (st k)))
  (def theirs (unless masked (st other-k)))
  (def accent (if (= side :left) :left :right))
  (def inner (* r 0.40))

  (array/push ops ["circle" cx cy (+ r 2) (color :edge)])
  (eachp [i angle] centers
    (def [start sweep] (sector-bounds centers i))
    (def hot (= i mine))
    (array/push ops ["wedge" cx cy inner r (+ start 1) (- sweep 2)
                     (color (cond hot :hot (even? i) :wedge :wedge-alt))])
    (def [tx ty] (polar cx cy (* r 0.70) angle))
    (def arc-width (clamp (* 0.70 r sweep (/ math/pi 180) 0.92) 20 (* r 0.62)))
    (def ink (color (cond hot :hot-text (and mine (nil? theirs)) :dim :text)))
    (if (not (nil? theirs))
      (if-let [title (wedge-title (pair-result side i theirs))]
        (array/push ops ["text" tx ty title (if (= 1 (length (glyphs title))) (* r 0.27) (* r 0.15))
                         ink "center" true arc-width])
        (array/push ops ["text" tx ty "·" (* r 0.2) (color :faint) "center" false arc-width]))
      (let [[one two] (row-preview side i)
            size (* r (if hot 0.17 0.15))]
        (if (empty? two)
          (array/push ops ["text" tx ty one size ink "center" hot arc-width])
          (do
            (array/push ops ["text" tx (- ty (* size 0.55)) one size ink "center" hot arc-width])
            (array/push ops ["text" tx (+ ty (* size 0.55)) two size ink "center" hot arc-width]))))))

  (array/push ops ["circle" cx cy (- inner 2) (color :panel)])
  (cond
    (and (not (nil? mine)) (not (nil? theirs)))
    (array/push ops ["text" cx cy (or (shown-title (pair-result side mine theirs)) "–")
                     (* r 0.36) (color :hot) "center" true (* inner 1.7)])

    (not (nil? mine))
    (array/push ops ["text" cx cy (sector-name side (in centers mine))
                     (* r 0.14) (color accent) "center" true (* inner 1.8)])

    (do
      (array/push ops ["text" cx cy (string n) (* r 0.12) (color :faint) "center" false inner])
      (unless masked
        (array/push ops ["dot" (string side) cx cy (- inner 8) (color accent)]))))
  ops)

(defn button-hints
  "[button result] for what each button would do from here."
  []
  (def btns (held-list))
  (def out @[])
  (each b hint-buttons
    (unless (has-item? btns b)
      (def all-btns (array/push (array ;btns) b))
      (def r (if (get hold-buttons b)
               (when-let [action (tap-action all-btns nil nil)]
                 @{:action action :mods @[]})
               (resolve-here all-btns nil nil)))
      (var title (shown-title r))
      # Previous field is one modifier away from next field: say so.
      (when (and (= title "⇥") (empty? btns))
        (when (= "⇤" (shown-title (resolve-here ["l1" b] nil nil)))
          (set title "next/L1:prev")))
      (def layer (when (get hold-buttons b) (layer-name (current-map) all-btns)))
      (cond
        (and title layer) (array/push out [(button-name b) (string title "/" layer)])
        layer (array/push out [(button-name b) layer])
        title (array/push out [(button-name b) title]))))
  out)

(defn state-chips
  "Modes, prefix, modifiers and layers that are in effect."
  []
  (def out @[])
  (def [mods layer] (held-mods (base-mode) (held-list)))
  (when-let [r (st :recording)] (array/push out (string "● REC " (length r))))
  (unless (= "input" (st :mode)) (array/push out (string "‹" (st :mode) "›")))
  (when-let [p (st :prefix)] (array/push out (string p "…")))
  (each b layer (array/push out (button-name b)))
  (each m all-mods
    (cond
      (has-item? mods m) (array/push out (get mod-names m))
      (get (st :locked) m) (array/push out (string (get mod-names m) " ■"))
      (get (st :oneshot) m) (array/push out (string (get mod-names m) " •"))))
  out)

(defn whichkey-canvas
  "The two thumb visualizers plus button hints."
  []
  (def w (screen :width))
  (def wide (screen :landscape))
  (def h (get-in config [:overlay (if wide :landscape-height :portrait-height)]))
  (def footer (if wide 0 44))
  (def r (min (- (/ (- h footer) 2) 6) (- (/ w 4) 7)))
  (def cy (/ (- h footer) 2))
  (def ops @[])
  (array/concat ops (stick-visual :left (+ r 6) cy r))
  (array/concat ops (stick-visual :right (- w r 6) cy r))

  (def hints (button-hints))
  (def chips (state-chips))
  (if wide
    (do
      (def mid (/ w 2))
      (def span (- w (* 4 r) 48))
      (def cols (max 1 (min 4 (math/floor (/ span 92)))))
      (def rows (math/ceil (/ (length hints) cols)))
      (def top (- h 12 (* 18 rows)))
      (when (> span 80)
        (unless (empty? chips)
          (array/push ops ["rect" (- mid (/ span 2)) (- top 36) span 24 (color :panel) 8])
          (array/push ops ["text" mid (- top 24) (string/join chips "  ") 14
                           (color :hot) "center" true (- span 8)]))
        (array/push ops ["rect" (- mid (/ span 2)) (- top 8) span (+ 12 (* 18 rows))
                         (with-alpha :panel 0.9) 8])
        (def cell (/ span cols))
        (eachp [i [b title]] hints
          (def x (+ (- mid (/ span 2)) (* cell (+ 0.5 (mod i cols)))))
          (def y (+ top 7 (* 18 (div i cols))))
          (array/push ops ["text" x y (string b " " title) 11 (color :text) "center" false (- cell 4)]))))
    (do
      (def cols (max 1 (math/ceil (/ (length hints) 2))))
      (def cell (/ w cols))
      (eachp [i [b title]] hints
        (def x (* cell (+ 0.5 (mod i cols))))
        (def y (+ (- h footer) 12 (* 19 (div i cols))))
        (array/push ops ["text" x y (string b " " title) 11 (color :text) "center" false (- cell 3)]))
      (unless (empty? chips)
        (array/push ops ["text" (/ w 2) 10 (string/join chips " ") 12
                         (color :hot) "center" true (max 60 (- w (* 2 r)))]))))
  [:canvas {:h h :vw w :ops ops}])

(defn status-bar
  "Slim bar with the touch escape to another keyboard."
  [title floating]
  [:row {:gap 4 :pad 2 :bg (if floating :clear :bg)}
   (txt title {:size 11 :weight 1 :lines 1
               :color (if-let [m (st :message)] (level-color (m :level)) :dim)})
   (btn "◫" |(run-command "overlay-toggle") {:size 12 :compact true})
   (btn "⋯" |(run-command "palette") {:size 12 :compact true})
   (btn "⌨" |(run-command "keyboard-switch") {:size 12 :compact true})])

(defn no-controller-view []
  [:col {:bg :bg :pad 8 :gap 6}
   (txt "No controller connected" {:color :dim :align :center})
   [:row {:gap 6}
    (btn "⌫" |(emit-key "DEL") {:weight 1})
    (btn "space" |(emit-text " ") {:weight 2})
    (btn "⏎" |(emit-key "RET") {:weight 1})]
   [:row {:gap 6}
    (btn "Switch keyboard" |(host :switch-ime) {:weight 2 :bg :hot :color :hot-text})
    (btn "Settings" |(open-pane "settings") {:weight 1})]])

(defn status-text []
  (cond
    (st :message) (get-in st [:message :text])
    (st :monitor) "A wizard is reading the controller"
    (not (engaged?)) "Radiin: passthrough · L3+R3 for input"
    (st :secure) "Secure field: echo, hooks and recording are off"
    (let [chips (state-chips)]
      (if (empty? chips) "Radiin" (string/join chips "  ")))))

(defn prompt-with-wheels
  ``A prompt with both thumbs still visible: beside it in landscape, below it
  in portrait. editable: give touch typing a real field.``
  [&opt editable]
  (def wide (screen :landscape))
  (def body (if (st :modal) (modal-view (if wide 3 4) editable) (capture-view)))
  (if (or (not (get-in config [:overlay :show])) (empty? (st :devices)))
    body
    (do
      (def r 92)
      (def size (* 2 (+ r 6)))
      (def side-weight (if wide size 1))
      (defn wheel [side]
        [:canvas {:weight side-weight :vw size :h size
                  :ops (stick-visual side (+ r 6) (+ r 6) r)}])
      (def chips (state-chips))
      (def state-line
        (unless (empty? chips)
          (txt (string/join chips "  ") {:color :hot :bold true :size 12 :align :center})))
      (if wide
        [:row {:bg :panel}
         (wheel :left)
         [:col {:weight (max size (- (screen :width) (* 2 size)))} state-line body]
         (wheel :right)]
        [:col {:bg :panel} body state-line [:row {} (wheel :left) (wheel :right)]]))))

(defn pane-header []
  (cond
    (st :shown) nil # the IME is already showing prompts and messages
    (or (st :modal) (st :capture)) (prompt-with-wheels true)
    (st :message) (txt (get-in st [:message :text])
                       {:color (level-color (get-in st [:message :level]))})))

(defn ime-view
  "[spec tree] for the IME window."
  []
  (def o (config :overlay))
  (cond
    # Prompts float: docking one in landscape squeezes the app to nothing, and
    # Android takes focus away from a text field that has no height.
    (or (st :modal) (st :capture)) [{:kind :ime :float true :solid true} (prompt-with-wheels)]
    (empty? (st :devices)) [{:kind :ime} (no-controller-view)]
    (or (not (engaged?)) (st :monitor) (not (o :show)))
    [{:kind :ime} (status-bar (status-text) false)]
    (let [floating (= :float (layout-style))]
      [{:kind :ime :float floating :alpha (if floating (o :opacity) 1)}
       [:col {:bg (if floating :clear :bg)}
        (whichkey-canvas)
        (status-bar (status-text) floating)]])))

(defn render-ime []
  (when (st :shown)
    (def [spec tree] (ime-view))
    (show-surface "ime" spec tree)))

(defn render
  "Called once at the end of every event that changed something."
  []
  (when (st :dirty)
    (put st :dirty false)
    (render-ime))
  (when (st :dirty-panes)
    (put st :dirty-panes false)
    (render-panes)))
