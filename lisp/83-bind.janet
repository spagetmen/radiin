# Interactive binding.
#
#   capture a chord -> choose an action -> see every consequence -> apply
#
# Each step works by controller or touch, over any app.

(def mod-combos
  [["plain" ""] ["Ctrl" "C-"] ["Alt" "M-"] ["Super" "s-"] ["Shift" "S-"]
   ["Ctrl+Alt" "C-M-"] ["Ctrl+Shift" "C-S-"] ["Alt+Shift" "M-S-"]
   ["Super+Shift" "s-S-"] ["Super+Ctrl" "s-C-"]])

(defn start-recording
  "Defined below; bind-chord needs the name."
  [&opt target]
  nil)

(defn pick-key [done]
  (def names
    (array/concat
      (seq [name :in (sort (keys named-keys))] {:title name :value name})
      (seq [c :in (string/bytes "abcdefghijklmnopqrstuvwxyz0123456789")]
        (def s (string/from-bytes c))
        {:title s :value s})))
  (read-choice
    "Which key? Filter, or type kbd syntax like C-x"
    names
    (fn [k]
      (def [ok parsed] (protect (parse-key k)))
      (cond
        (not ok) (do
                   (flash parsed :error)
                   (pick-key done))
        (empty? (parsed :mods))
        (read-choice (string "Modifiers for " k)
                     (map (fn [[title prefix]] {:title title :value prefix}) mod-combos)
                     |(done [:key (string $ k)]))
        (done [:key k])))
    {:free true}))

(defn pick-command [done]
  (read-choice "Command"
               (seq [name :in (sort (keys commands))]
                 {:title name :value name :detail (get-in commands [name :doc])})
               |(done [:cmd $])))

(defn create-keymap [title parent done]
  (read-text title ""
             (fn [raw]
               (def name (string/trim raw))
               (if (or (empty? name) (get keymaps name))
                 (flash "That keymap name is empty or taken" :error)
                 (do
                   (change-config |(put-in $ [:maps name] (if parent @{:parent parent} @{})))
                   (done name))))))

(defn pick-map [title new-title parent done]
  (def items (seq [name :in (map-names)] {:title name :value name}))
  (array/push items {:title "＋ New…" :value :new})
  (read-choice title items
               (fn [v] (if (= v :new) (create-keymap new-title parent done) (done v)))))

(defn pick-app [done]
  (read-choice "App"
               (map (fn [a] {:title (get a :label) :value (get a :package)}) (installed-apps))
               |(done [:cmd "open-app" $])))

(def action-kinds
  [["Type text…" :text] ["Press a key…" :key] ["Modifier (hold or tap)…" :mod]
   ["Modifier lock…" :lock] ["Command…" :cmd] ["Prefix keymap…" :map] ["Mode…" :mode]
   ["Open an app…" :app] ["Open a link…" :url] ["Lisp expression…" :lisp]])

(defn pick-action [kind done]
  (case kind
    :text (read-text "Text to type" "" |(if (empty? $) (flash "Empty text" :error) (done [:text $])))
    :key (pick-key done)
    :mod (read-choice "Modifier"
                      (map |{:title (get mod-names $) :value $} [:super :ctrl :alt :shift])
                      |(done [:mod $]))
    :lock (read-choice "Lock which modifier"
                       (map |{:title (get mod-names $) :value $} [:shift :ctrl :alt :super])
                       |(done [:lock $]))
    :cmd (pick-command done)
    :map (pick-map "Open which keymap as a prefix" "New prefix keymap name" nil |(done [:map $]))
    :mode (pick-map "Switch to which mode" "New mode name" "input" |(done [:mode $]))
    :app (pick-app done)
    :url (read-text "Link" "https://" |(done [:cmd "open-url" $]))
    :lisp (read-text "Lisp to evaluate" ""
                     (fn [src]
                       (def [ok err] (protect (parse-all src)))
                       (if ok (done [:lisp src]) (flash err :error))))))

(defn apply-edits [edits]
  (bind-all edits)
  (feedback :lock)
  (flash (string "Saved " (chord-title (get-in edits [0 1])) ". Undo is in the Menu keymap"))
  (refresh-panes))

(defn both-hands
  "Edits plus the mirror image of each, unless an edit already covers that chord."
  [edits]
  (def out (array ;edits))
  (each [name chord action] edits
    (when-let [twin (mirror-chord chord)]
      (unless (some (fn [[n c]] (and (= n name) (= c twin))) out)
        (array/push out [name twin action]))))
  out)

(defn swap-edits
  "Put action on chord and move what was there to where action used to live."
  [name chord action]
  (def current (get-in keymaps [name chord]))
  (def twin (mirror-chord chord))
  (def homes (filter (fn [[m c]] (and (= m name) (not= c chord) (not= c twin))) (where-is action)))
  (def one-home
    (case (length homes)
      1 true
      2 (= (get-in homes [1 1]) (mirror-chord (get-in homes [0 1])))
      false))
  (when (and current (not= current :unbound)
             (not (same-action? current action))
             one-home)
    (both-hands [[name chord action] [name (get-in homes [0 1]) current]])))

(defn confirm-edits
  "Show the consequences, then apply, swap, or back out."
  [given again]
  (def [name chord action] (first given))
  (def swapping (> (length given) 1))
  (def edits (both-hands given))
  (def mirrored (> (length edits) (length given)))
  (def notes (assess edits))
  (def items @[])
  (unless (blocked? notes)
    (array/push items {:title (string (cond
                                        swapping "Apply swap"
                                        (= action :unbound) "Unbind"
                                        (nil? action) "Reset to default"
                                        "Bind")
                                      (if mirrored " (both hands)" ""))
                       :value :apply})
    (when (and (not swapping) (indexed? action))
      (when-let [both (swap-edits name chord action)]
        (unless (blocked? (assess both))
          (def [_ other moved] (in both 1))
          (array/push items {:title (string "Swap: move " (action-title moved) " to " (chord-title other))
                             :value :swap})))))
  (when (and mirrored (not swapping) (not (blocked? (assess given))))
    (array/push items {:title "Only this chord, without its mirror" :value :one}))
  (array/push items {:title "Choose again" :value :again})
  (array/push items {:title "Cancel" :value :cancel})
  (read-choice
    (string (chord-title chord) " → "
            (if (nil? action) "default" (action-describe action)) "  [" name "]")
    items
    (fn [v]
      (case v
        :apply (apply-edits edits)
        :one (apply-edits given)
        :swap (apply-edits (swap-edits name chord action))
        :again (again)))
    {:notes notes}))

(defn bind-chord
  "The action menu for one chord. preset skips straight to confirmation."
  [name chord &opt preset]
  (defn again [] (bind-chord name chord))
  (defn confirm [action] (confirm-edits [[name chord action]] again))
  (if preset
    (confirm preset)
    (do
      (def own (get-in keymaps [name chord]))
      (def hit (lookup name chord))
      (def p (parse-chord chord))
      (def derived (unless hit (resolve-chord name "input" (p :btns) (p :ls) (p :rs))))
      (def items (map (fn [[title v]] {:title title :value v}) action-kinds))
      (array/push items {:title "Record a macro…" :value :record})
      (when (and own (not= own :unbound))
        (array/push items {:title "Append a step to what is here…" :value :append})
        (array/push items {:title "Swap with another chord…" :value :swap}))
      (when hit
        (array/push items {:title "Unbind" :value :unbind}))
      (when (not (nil? (get-in config [:keymap name chord])))
        (array/push items {:title "Reset to default" :value :reset}))
      (array/push items {:title (string "Change keymap (now " name ")") :value :change-map})
      (read-choice
        (string (chord-title chord) " in " name ": now "
                (cond
                  hit (action-describe (first hit))
                  derived (action-title (derived :action) (derived :mods))
                  "nothing"))
        items
        (fn [v]
          (case v
            :record (start-recording {:map name :chord chord})
            :append (read-choice
                      "Append what"
                      (map (fn [[title kind]] {:title title :value kind}) action-kinds)
                      (fn [kind]
                        (pick-action kind
                                     (fn [step]
                                       (def steps (if (= :seq (first own)) (slice own 1) [own]))
                                       (confirm [:seq ;(map |(tuple ;$) steps) step])))))
            :swap (capture-chord
                    (string "Swap " (chord-title chord) " with which chord?")
                    (fn [other]
                      (def there (or (get-in keymaps [name other]) :unbound))
                      (confirm-edits [[name chord there] [name other own]] again))
                    name)
            :unbind (confirm :unbound)
            :reset (confirm-edits [[name chord nil]] again)
            :change-map (pick-map "Bind in which keymap" "New keymap name" nil |(bind-chord $ chord))
            (pick-action v confirm)))))))

(defn bind-interactively
  "Capture a chord and bind it."
  [&opt name preset]
  (default name (base-mode))
  (capture-chord (if preset
                   (string "Bind " (action-describe preset) " to which chord?")
                   (string "Chord to bind in " name))
                 |(bind-chord name $ preset)
                 name))

# ---- macro recording

(var recording-target nil)

(defn start-recording [&opt target]
  (set recording-target target)
  (put st :recording @[])
  (when (and (st :ime) (not (input-active?))) (set-input true))
  (feedback :lock)
  (flash "Recording. Menu, then Y to finish")
  (refresh-panes))

(defn stop-recording []
  (def steps (st :recording))
  (def target recording-target)
  (put st :recording nil)
  (set recording-target nil)
  (if (empty? steps)
    (flash "Nothing recorded")
    (do
      (def action (steps->action steps))
      (if target
        (bind-chord (target :map) (target :chord) action)
        (bind-interactively nil action))))
  (refresh-panes))

# ---- parked bindings

(defn place-parked
  "Give a binding displaced by a split change a new home."
  [entry]
  (def {:map name :action action} entry)
  (capture-chord
    (string "New chord for " (action-describe action) " (was " (entry :was) ")")
    (fn [chord]
      (def edits (both-hands [[name chord action]]))
      (def notes (assess edits))
      (read-choice
        (string (chord-title chord) " → " (action-describe action))
        (if (blocked? notes)
          [{:title "Cancel" :value :no}]
          [{:title "Place it" :value :yes} {:title "Cancel" :value :no}])
        (fn [v]
          (when (= v :yes)
            (change-config
              (fn [c]
                (put c :keymap ((with-edits c edits) :keymap))
                (put c :parked
                     (filter |(not (deep= (freeze $) (freeze entry))) (c :parked)))))
            (refresh-panes)))
        {:notes notes}))
    name))
