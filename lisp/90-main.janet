# Commands, boot and the single entry point Android calls.

(defcmd palette "Run any command (M-x)" []
  (read-choice "M-x"
               (seq [name :in (sort (keys commands))]
                 {:title name :value name :detail (get-in commands [name :doc])})
               run-command))

(defcmd cancel "Cancel prefix, modifiers, recording or prompt (C-g)" []
  (each k [:modal :capture :prefix :recording] (put st k nil))
  (table/clear (st :oneshot))
  (table/clear (st :locked))
  (put st :mode "input")
  (sync-engaged)
  (feedback :mod))

(defcmd clear-state "Clear modifiers, locks, prefix and modes such as nav" []
  (def active (or (not (empty? (st :oneshot))) (not (empty? (st :locked)))
                  (st :prefix) (not= "input" (st :mode))))
  (table/clear (st :oneshot))
  (table/clear (st :locked))
  (put st :prefix nil)
  (put st :mode "input")
  (when active
    (feedback :mod)
    (unless (or (st :modal) (st :capture)) (flash "Cleared")))
  (refresh))

(defcmd input-toggle "Toggle input mode and passthrough" []
  (set-input (not (input-active?))))

(defcmd overlay-toggle "Show or hide which-key" []
  (set-option [:overlay :show] (not (get-in config [:overlay :show])))
  (when (and (st :ime) (not (st :shown))) (host :show-self)))

(defcmd overlay-layout "Switch which-key between docked and floating" []
  (def k (if (screen :landscape) :landscape :portrait))
  (set-option [:overlay k] (if (= :float (get-in config [:overlay k])) :dock :float)))

(defcmd nav-toggle "Toggle navigation mode" []
  (set-mode (if (= "nav" (st :mode)) "input" "nav")))

(defcmd bind "Bind a chord interactively" [&opt name]
  (bind-interactively name))

(defcmd describe-key "Say what a chord does" []
  (def mode (base-mode))
  (capture-chord
    "Describe which chord?"
    (fn [chord]
      (def {:btns btns :ls ls :rs rs} (parse-chord chord))
      (def r (resolve-chord mode mode btns ls rs))
      (read-choice (string (chord-title chord) ": "
                           (cond
                             (nil? r) "unbound"
                             (empty? (r :mods)) (action-describe (r :action))
                             (action-title (r :action) (r :mods))))
                   [{:title "OK" :value :ok} {:title "Rebind" :value :bind}]
                   (fn [v] (when (= v :bind) (bind-chord mode chord)))))))

(defcmd where-is "Find the chords that type something" []
  (read-text "Find the chords for which text?" ""
             (fn [s]
               (def hits (where-is [:text s]))
               (flash (if (empty? hits)
                        (string s " is not bound")
                        (string/join (map (fn [[m c]] (string (chord-title c) " (" m ")")) hits) ", "))))))

(defcmd macro-record "Start or finish recording a macro" []
  (if (st :recording) (stop-recording) (start-recording)))

(defcmd undo "Undo the last config change" []
  (flash (if (undo-config) "Undone" "Nothing to undo")))

(defcmd keyboard-switch "Switch to another keyboard" []
  (host :switch-ime))

(defcmd keyboard-pick "Show the keyboard picker" []
  (host :pick-ime))

(each [name pane doc] [["settings" "settings" "Open Radiin settings"]
                       ["keymap" "keymap" "Browse and edit keymaps"]
                       ["splits" "splits" "Change stick splits"]
                       ["tune" "tune" "Tune chord detection"]
                       ["buttons" "buttons" "Identify controller buttons"]
                       ["haptics" "haptics" "Tune rumble"]
                       ["conflicts" "conflicts" "Review conflicts"]
                       ["repl" "repl" "Open the Lisp REPL"]
                       ["init-file" "init" "Edit init.janet"]]
  (register-command name doc |(open-pane pane)))

(defcmd calibrate "Calibrate both sticks" []
  (calibrate))

(defcmd eval "Evaluate Lisp from the minibuffer" []
  (read-text "Eval" "" |(flash (truncate (repl-eval $) 80))))

(defcmd open-app "Launch an app" [&opt package]
  (if package
    (open-app package)
    (read-choice "Open app"
                 (map (fn [a] {:title (get a :label) :value (get a :package)}) (installed-apps))
                 open-app)))

(defcmd open-url "Open a link" [&opt url]
  (if url (open-url url) (read-text "Link" "https://" open-url)))

(defcmd open-file "Pick a text file and type its contents" []
  (pick-file (fn [uri]
               # The editor regains focus a moment after the picker closes.
               (when uri (after 600 |(emit-text (read-uri uri)))))
             "text/*"))

(each name ["copy" "cut" "paste" "select-all"]
  (register-command name (string name " in the focused field") |(edit-action name)))

(each name ["back" "home" "recents" "notifications" "quick-settings" "screenshot" "lock-screen"]
  (register-command name (string "System " name " (accessibility helper)") |(global-action name)))

(var torch false)

(defcmd flashlight "Toggle the torch (demo of java/* reflection)" []
  (def cm (java/call (java/context) "getSystemService" "camera"))
  (def ids (java/call cm "getCameraIdList"))
  (set torch (not torch))
  (java/call cm "setTorchMode" (first ids) torch)
  (java/release cm))

(defcmd battery "Show battery level in a popup" []
  (popup "Battery" (string (battery) "%") 2500))

(defcmd export-config "Save config to a file" []
  (create-file "radiin.jdn"
               (fn [uri]
                 (when uri
                   (write-uri uri (encode-config config))
                   (toast "Config exported")))))

(defcmd import-config "Load config from a file" []
  (pick-file
    (fn [uri]
      (when uri
        (def loaded (decode-config (read-uri uri)))
        (open-pane "settings")
        (read-choice "Replace your config? Its Lisp bindings will be able to run code."
                     [{:title "Keep mine" :value :no} {:title "Replace" :value :yes}]
                     (fn [v]
                       (when (= v :yes)
                         (change-config (fn [c] (table/clear c) (merge-into c loaded)))
                         (toast "Config imported"))))))))

(defcmd reset-config "Return everything to defaults" []
  (read-choice "Reset all bindings and tuning?"
               [{:title "Keep mine" :value :no} {:title "Reset (undoable)" :value :yes}]
               (fn [v]
                 (when (= v :yes)
                   (change-config (fn [c] (table/clear c) (merge-into c (default-config))))))))

(defcmd reload-init "Evaluate init.janet again" []
  (when-let [src (read-file "init.janet")]
    (lisp-eval src "init.janet")
    (flash "init.janet reloaded")))

# ---- boot

(defn apply-config []
  (each side [:left :right]
    (def s (get-in config [:sticks side]))
    (rd/stick-config (recognizers side)
                     (merge (config :tuning)
                            {:centers (centers-of s) :cx (s :cx) :cy (s :cy) :scale (s :scale)})))
  (rebuild-keymaps)
  (unless (get keymaps (st :mode)) (put st :mode "input"))
  (when (and (st :prefix) (not (get keymaps (st :prefix)))) (put st :prefix nil))
  (put st :ls nil)
  (put st :rs nil)
  (merge-into st {:ls-used true :rs-used true})
  (sync-engaged)
  (refresh-panes))

(defn set-screen [info]
  (each k [:width :height :landscape]
    (unless (nil? (get info k)) (put screen k (get info k)))))

(defn boot [info]
  (set-screen info)
  (put st :devices (get info :devices @[]))
  (load-config)
  (try (apply-config)
    ([err]
      (report-error "config" err)
      (set config (default-config))
      (apply-config)))
  (when-let [src (read-file "init.janet")]
    (try (lisp-eval src "init.janet")
      ([err] (report-error "init.janet" err))))
  (run-hooks :boot)
  (refresh-panes)
  true)

(defn editor-event [info]
  (put st :editor (truthy? (get info :active)))
  (put st :secure (truthy? (get info :secure)))
  (put st :package (get info :package))
  (when (st :secure) (put st :message nil))
  # A manual override only lasts while it disagrees with the automatic choice.
  (when (= (st :manual) (auto-engaged?)) (put st :manual nil))
  (sync-engaged)
  (run-hooks :editor info)
  (refresh))

(defn devices-event [devices]
  (put st :devices devices)
  (when (empty? devices)
    (table/clear (st :down))
    (table/clear (st :swallowed))
    (when escape-timer (cancel-timer escape-timer) (set escape-timer nil))
    (reset-transient))
  (refresh-panes))

(defn handle-event [kind args]
  (case kind
    "axes" (axes ;args)
    "key" (button ;args)
    "fallback" (fallback ;args)
    "timer" (do (fire-timer (first args)) nil)
    "ui" (do
           (ui-event (get args 0) (get args 1))
           (refresh)
           nil)
    "callback" (do (run-callback ;args) (refresh-panes) nil)
    "proxy" (run-callback ;args)
    "command" (do (run-command ;args) (refresh-panes) nil)
    "editor" (do (editor-event (first args)) nil)
    "ime" (do
            (put st :ime (first args))
            (unless (first args)
              (merge-into st {:editor false :shown false :secure false})
              (put st :manual nil))
            (sync-engaged)
            (refresh-panes)
            nil)
    "shown" (do
              (put st :shown (first args))
              # Hiding the keyboard must not leave an invisible prompt eating input.
              (when (and (not (first args)) (or (st :modal) (st :capture)) (not (host :pane-visible)))
                (put st :modal nil)
                (put st :capture nil)
                (sync-engaged))
              # Panes show prompts only while the keyboard window is not doing so.
              (refresh-panes)
              nil)
    "screen" (do (set-screen (first args)) (refresh-panes) nil)
    "devices" (do (devices-event (first args)) nil)
    "pane-hidden" (do (run-hooks :pane-hidden (first args)) (refresh) nil)
    "pane-open" (do (put open-panes (first args) true) (refresh-panes) nil)
    "pane-closed" (do
                    (put open-panes (first args) nil)
                    (run-hooks :pane-closed (first args))
                    (refresh)
                    nil)
    "eval" (string/format "%q" (lisp-eval (first args) "adb"))
    "boot" (boot (first args))
    (errorf "unknown event %s" kind)))

(defn on-event
  "Every event from Android arrives here."
  [kind & args]
  (def result
    (try (handle-event kind args)
      ([err fib]
        (def text (if (bytes? err) (string err) (string/format "%q" err)))
        (report-error kind text)
        (when (= kind "eval") (string "error: " text)))))
  (try (render)
    ([err] (host :log (string "render: " err))))
  result)
