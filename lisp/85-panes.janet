# Settings, all of it built from the same public primitives init.janet gets.

(defn nav-button [title pane]
  (btn title |(open-pane pane) {:align :left}))

(defn choice-row [title path options]
  (def current (get-in config path))
  [:col {:gap 4}
   (txt title {:size 13})
   [:row {:gap 4}
    (seq [[name v] :in options]
      (btn name |(set-option path v)
           (if (= current v)
             {:weight 1 :compact true :bg :hot :color :hot-text}
             {:weight 1 :compact true})))]])

(defn slider-row [[section k title lo hi step]]
  (def v (get-in config [section k]))
  [:col {}
   [:row {}
    (txt title {:size 13 :weight 1})
    (txt (string (round-to v step)) {:size 13 :color :hot :mono true})]
   [:slider {:value v :min lo :max hi :step step
             :on-change |(set-option [section k] (round-to $ step))}]])

(defn specs-of [section]
  (filter |(= section (first $)) tuning-spec))

(defn settings-view []
  (def status (host :status))
  (def problems (length (audit)))
  (def parked (length (config :parked)))
  (defn step-row [title ok f]
    [:row {:gap 6}
     (txt (string (if ok "✓ " "○ ") title) {:weight 1 :color (if ok :right :text)})
     (unless ok (btn "Fix" f))])
  [(heading "SETUP")
   (step-row "Radiin keyboard enabled" (get status :enabled)
             |(intent {:action "android.settings.INPUT_METHOD_SETTINGS"}))
   (step-row "Radiin is the current keyboard" (get status :selected) |(host :pick-ime))
   (step-row "Controller connected" (not (empty? (st :devices)))
             |(intent {:action "android.settings.BLUETOOTH_SETTINGS"}))
   (step-row "Popups over apps (optional)" (get status :overlay)
             |(intent {:action "android.settings.action.MANAGE_OVERLAY_PERMISSION"
                       :data (string "package:" (get status :package))}))
   (step-row "Notifications (optional)" (get status :notifications)
             |(request-permission "android.permission.POST_NOTIFICATIONS"))
   (step-row "System actions: back, home… (optional)" (get status :accessibility)
             |(intent {:action "android.settings.ACCESSIBILITY_SETTINGS"}))
   (map |(txt (string "· " (get $ :name) (if (get $ :rumble) " · rumble" " · no rumble"))
              {:size 12 :color :dim})
        (st :devices))

   (heading "MAKE IT YOURS")
   (nav-button "Keymaps and bindings" "keymap")
   (nav-button "Splits and generator" "splits")
   (nav-button "Calibrate sticks" "calibrate")
   (nav-button "Tune chord detection" "tune")
   (nav-button "Identify buttons, M1 and M2" "buttons")
   (nav-button "Haptics" "haptics")
   (nav-button "Overlay" "overlay")
   (nav-button (string "Conflicts"
                       (if (pos? (+ problems parked)) (string " (" (+ problems parked) ")") ""))
               "conflicts")

   (heading "TRY IT")
   [:edit {:text "" :hint "Tap here and chord something" :color :text :scratch true}]

   (heading "HACK IT")
   (nav-button "Lisp REPL" "repl")
   (nav-button "init.janet" "init")

   (heading "CONFIG")
   [:row {:gap 4}
    (btn "Undo" |(run-command "undo") {:weight 1})
    (btn "Export" |(run-command "export-config") {:weight 1})
    (btn "Import" |(run-command "import-config") {:weight 1})
    (btn "Reset" |(run-command "reset-config") {:weight 1})]])

(define-pane "settings" "Radiin" settings-view)

# ---- splits

(defn split-section [side]
  (def s (get-in config [:sticks side]))
  (def centers (centers-of s))
  [(heading (if (= side :left) "LEFT STICK" "RIGHT STICK"))
   [:row {:gap 4}
    (seq [n :range-to [min-split max-split]]
      (btn (string n) |(set-split side n)
           (if (= n (s :n))
             {:weight 1 :compact true :bg :hot :color :hot-text}
             {:weight 1 :compact true})))]
   [:row {:gap 4}
    (txt (string "Rotation " (s :rot) "°") {:weight 1})
    (btn "−5°" |(set-split side (s :n) (max -180 (- (s :rot) 5))) {:compact true})
    (btn "0" |(set-split side (s :n) 0) {:compact true})
    (btn "+5°" |(set-split side (s :n) (min 180 (+ (s :rot) 5))) {:compact true})]
   (txt (string/join (map |(sector-name side $) centers) "  ") {:size 12 :color :dim})])

(defn splits-view []
  (def [nl nr] [(get-in config [:sticks :left :n]) (get-in config [:sticks :right :n])])
  (def parked (length (config :parked)))
  (def layout (config :layout))
  (defn edit-layout [title k]
    (btn title |(read-text title (layout k) (fn [v] (set-option [:layout k] v))) {:align :left}))
  (def mirrored (mirroring config))
  [(txt (string nl " × " nr " = " (* nl nr) " chords per layer"
                (if mirrored ", mirrored" ""))
        {:color :hot})
   (choice-row "Mirror the sticks, so every chord works from either hand" [:layout :mirror]
               [["Mirrored" true] ["Independent" false]])
   (when (and (layout :mirror) (not mirrored))
     (txt "Not mirrored right now: that needs the same split on both sticks, with opposite rotations."
          {:size 12 :color :warn}))
   (txt "Changing a split regenerates the layout. Your bindings move to the nearest angle, and collisions are parked in Conflicts."
        {:size 12 :color :dim})
   (when (pos? parked) (btn (string parked " parked, review") |(open-pane "conflicts")))
   (split-section :left)
   (split-section :right)
   (heading "GENERATOR ORDER (most frequent first)")
   (edit-layout "Letters" :letters)
   (edit-layout "Numbers" :digits)
   (edit-layout "Punctuation (easiest symbol slots)" :punct)
   (edit-layout "Symbols" :symbols)])

(define-pane "splits" "Splits and generator" splits-view)

# ---- tuning

(defn tune-live []
  (if (get-in st [:monitor :pane])
    (stop-monitor)
    (start-monitor @{:pane "tune"
                     :button (fn [raw name down t] (when (and down (= name "b")) (stop-monitor)))})))

(defn tune-view []
  (def w (- (screen :width) 24))
  (def r (min 90 (- (/ w 4) 6)))
  (def live (get-in st [:monitor :pane]))
  [(when live
     [:canvas {:h (+ 8 (* 2 r)) :vw w
               :ops (array/concat (stick-visual :left (+ r 2) (+ r 4) r)
                                  (stick-visual :right (- w r 2) (+ r 4) r))}])
   (btn (if live "Stop live test (B)" "Live test: feel the detents") tune-live)
   (choice-row "Commit a chord when" [:behavior :commit]
               [["A stick returns" :release] ["Both settle" :engage]])
   (choice-row "Input mode in text fields" [:behavior :auto-engage]
               [["Automatic" true] ["Only by toggle" false]])
   (map slider-row (specs-of :tuning))])

(define-pane "tune" "Tune chord detection" tune-view)

# ---- haptics

(def haptic-kinds
  [[:detent "Sector detent"] [:commit "Chord committed"] [:error "Unbound or error"]
   [:mod "Modifier"] [:lock "Lock or saved"] [:engaged "Input mode toggled"]])

(defn haptics-view []
  [(choice-row "Rumble" [:haptics :enabled] [["On" true] ["Off" false]])
   (choice-row "Also use the phone motor" [:haptics :phone] [["On" true] ["Off" false]])
   (map slider-row (specs-of :haptics))
   (seq [[k title] :in haptic-kinds]
     (def [ms amp] (get-in config [:haptics k]))
     [:col {}
      [:row {:gap 4}
       (txt title {:weight 1 :bold true})
       (btn "Feel" |(feedback k) {:compact true})]
      (txt (string "Length " ms " ms") {:size 12 :color :dim})
      [:slider {:value ms :min 5 :max 200 :step 1
                :on-change |(set-option [:haptics k] @[(math/round $) amp])}]
      (txt (string "Strength " (math/round (* 100 amp)) "%") {:size 12 :color :dim})
      [:slider {:value amp :min 0.05 :max 1 :step 0.01
                :on-change |(set-option [:haptics k] @[ms (round-to $ 0.01)])}]])])

(define-pane "haptics" "Haptics" haptics-view)

# ---- overlay

(defn overlay-view []
  [(choice-row "Which-key" [:overlay :show] [["Shown" true] ["Hidden" false]])
   (choice-row "Portrait" [:overlay :portrait] [["Docked" :dock] ["Floating" :float]])
   (choice-row "Landscape" [:overlay :landscape] [["Docked" :dock] ["Floating" :float]])
   (choice-row "Hide what is typed in password fields" [:overlay :mask-secure]
               [["Yes" true] ["No" false]])
   (map slider-row (specs-of :overlay))])

(define-pane "overlay" "Overlay" overlay-view)

# ---- keymaps

(var keymap-shown "input")
(var layer-shown :buttons)

(defn chord-layer [chord]
  (def {:btns btns :ls ls :rs rs} (parse-chord chord))
  (if (or ls rs) (chord-id btns nil nil) :buttons))

(defn keymap-view []
  (unless (get keymaps keymap-shown) (set keymap-shown "input"))
  (def m (get keymaps keymap-shown))
  (def layers (distinct (map chord-layer (sort (keys m)))))
  (unless (has-item? layers layer-shown) (set layer-shown (get layers 0 :buttons)))
  (def ordered (sort (filter |(= layer-shown (chord-layer $)) (keys m))))
  [[:row {:gap 4}
    (btn (string "Keymap: " keymap-shown)
         |(read-choice "Keymap" (map-names) (fn [v] (set keymap-shown v) (refresh-panes)))
         {:weight 1})
    (btn "＋ Bind by chord" |(bind-interactively keymap-shown) {:weight 1 :bg :hot :color :hot-text})]
   (seq [i :range [0 (length layers) 3]]
     [:row {:gap 4}
      (seq [layer :in (array/slice layers i (min (length layers) (+ i 3)))]
        (btn (case layer :buttons "Buttons" "" "Sticks" (string (chord-title layer) " + sticks"))
             (fn [] (set layer-shown layer) (refresh-panes))
             (if (= layer layer-shown)
               {:weight 1 :compact true :bg :hot :color :hot-text}
               {:weight 1 :compact true})))])
   (txt "Tap a row to rebind, swap or unbind. • marks your changes." {:size 12 :color :dim})
   (seq [chord :in ordered]
     (def custom (get-in config [:keymap keymap-shown chord]))
     (btn (string (if custom "• " "   ") (chord-title chord) "   →   " (action-describe (get m chord)))
          |(bind-chord keymap-shown chord)
          {:align :left :size 13 :compact true :color (if custom :hot :text)}))])

(define-pane "keymap" "Keymaps" keymap-view)

# ---- conflicts

(defn conflicts-view []
  (def problems (audit))
  (def parked (config :parked))
  [(heading "PROBLEMS")
   (if (empty? problems) (txt "None." {:color :right}) (map note-line problems))
   (heading "PARKED BY SPLIT CHANGES")
   (if (empty? parked) (txt "None." {:color :right}))
   (seq [[i p] :pairs parked]
     [:row {:gap 4}
      (txt (string (p :was) " → " (action-describe (p :action))) {:weight 1 :size 13})
      (btn "Place" |(place-parked p) {:compact true})
      (btn "Drop" |(change-config (fn [c] (array/remove (c :parked) i))) {:compact true})])
   (heading "YOUR CHANGES")
   (seq [name :in (sort (keys (config :keymap)))
         chord :in (sort (keys (get-in config [:keymap name])))]
     (btn (string name ": " (chord-title chord) " → " (action-describe (get-in config [:keymap name chord])))
          |(bind-chord name chord)
          {:align :left :size 12 :compact true}))])

(define-pane "conflicts" "Conflicts" conflicts-view)

# ---- REPL and init.janet

(var repl-source "")
(def repl-log @[])

(defn repl-eval [src]
  (def output @"")
  (def result
    (try (with-dyns [:out output] (string/format "%q" (lisp-eval src "repl")))
      ([err] (string "error: " err))))
  (array/push repl-log (string "› " src "\n" output result))
  (when (> (length repl-log) 20) (array/remove repl-log 0))
  result)

(defn repl-view []
  [[:edit {:text repl-source :hint "(toast \"hello\")" :mono true :multiline true :color :text
           :on-change |(set repl-source $)}]
   (btn "Eval" (fn [] (repl-eval repl-source) (refresh-panes)))
   (txt "Everything is redefinable. Try (doc emit-text) or (sorted (keys commands))."
        {:size 12 :color :dim})
   (map |(txt $ {:mono true :size 12}) (reverse repl-log))])

(define-pane "repl" "Lisp" repl-view)

(def init-template
  ``# init.janet runs after Radiin boots. The whole environment is yours.
#
# (defcmd standup "Type today's standup header" []
#   (emit-text "Standup: ")
#   (toast "Go!"))
#
# (define-pane "hello" "Hello"
#   (fn [] [(txt "Built in Lisp") (btn "Buzz" |(vibrate 80 0.8))]))
``)

(var init-source nil)

(defn init-view []
  (when (nil? init-source) (set init-source (or (read-file "init.janet") init-template)))
  [[:edit {:text init-source :mono true :multiline true :size 12 :color :text
           :on-change |(set init-source $)}]
   (btn "Save and evaluate"
        (fn []
          (write-file "init.janet" init-source)
          (try (do (lisp-eval init-source "init.janet") (toast "init.janet loaded"))
            ([err] (toast (string err) true)))
          (refresh-panes)))])

(define-pane "init" "init.janet" init-view)
