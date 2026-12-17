# Android, from Lisp.
#
# The curated calls cover the common cases. java/* at the bottom reaches the
# rest of the platform by reflection, within this app's permissions.

(defn toast
  "Show a system toast."
  [text &opt long]
  (host :toast (string text) (truthy? long)))

(defn- tap-target [x]
  (cond
    (function? x) (string "cb:" (callback x))
    x (string "cmd:" x)))

(defn notify
  ``(notify {:id 1 :title "Build" :text "done" :on-tap f :actions [["Retry" "cmd"]]})
  Targets are functions, or command names (which survive a process restart).``
  [opts]
  (host :notify {:id (get opts :id 1)
                 :title (string (get opts :title "Radiin"))
                 :text (string (get opts :text ""))
                 :tap (tap-target (get opts :on-tap))
                 :actions (map (fn [[title target]] [title (tap-target target)])
                               (get opts :actions []))}))

(defn cancel-notification [id]
  (host :notify-cancel id))

(defn clipboard
  "The clipboard's text, or nil."
  []
  (host :clip-get))

(defn set-clipboard [text]
  (host :clip-set (string text)))

(defn intent
  ``Start an activity (:kind :activity), service or broadcast:
  (intent {:action "..." :data "geo:0,0" :type :package :class :categories [] :extras {}})``
  [spec]
  (host :intent spec))

(defn open-url [url]
  (intent {:action "android.intent.action.VIEW" :data url}))

(defn share-text [text]
  (intent {:action "android.intent.action.SEND" :type "text/plain"
           :extras {"android.intent.extra.TEXT" (string text)} :chooser true}))

(defn installed-apps
  "Launchable apps as [{:label :package}]."
  []
  (host :apps))

(defn open-app [package]
  (host :launch package))

(defn pick-file
  "(pick-file f): f gets the chosen document's uri, or nil if cancelled."
  [f &opt mime]
  (var id nil)
  (set id (callback (fn [uri] (release-callback id) (f uri))))
  (host :pick-file id {:type (or mime "*/*")}))

(defn create-file
  "(create-file name f): ask where to save, then f gets the uri."
  [name f &opt mime]
  (var id nil)
  (set id (callback (fn [uri] (release-callback id) (f uri))))
  (host :pick-file id {:save name :type (or mime "text/plain")}))

(defn read-uri [uri]
  (host :read-uri uri))

(defn write-uri [uri text]
  (host :write-uri uri (string text)))

(defn read-file
  "Read a file from Radiin's private directory, or nil."
  [name]
  (host :read name))

(defn write-file [name text]
  (host :write name (string text)))

(defn request-permission
  "Ask for a runtime permission that the manifest declares."
  [name]
  (host :permission name))

(defn can-overlay? []
  (host :can-overlay))

(defn global-action
  ``Back, home, recents, notifications, quick-settings, lock or screenshot.
  Needs the optional accessibility helper.``
  [name]
  (host :global (string name)))

(defn edit-action
  "copy, cut, paste, select-all, undo or redo in the focused field."
  [name]
  (host :edit-action (string name)))

(defn battery
  "Battery percent."
  []
  (host :battery))

(defn vibrate
  "One-off rumble: ms, amplitude 0..1, :left :right or :both."
  [ms &opt amp side]
  (host :rumble ms (or amp 0.5) (or side :both) false))

# ---- the whole platform

(defn java/context
  "The application Context."
  []
  (host :java-context))

(defn java/ime
  "The live InputMethodService, or nil."
  []
  (host :java-ime))

(defn java/class [name]
  (host :java-class name))

(defn java/new
  "(java/new \"android.content.Intent\" \"android.intent.action.VIEW\")"
  [class-name & args]
  (host :java-new class-name (array ;args)))

(defn java/call
  ``(java/call target "method" args...). target is a handle or a class name
  for statics. Objects come back as handles.``
  [target method & args]
  (host :java-call target method (array ;args)))

(defn java/get [target field]
  (host :java-get target field))

(defn java/proxy
  "An object implementing a Java interface; f gets the method name and args."
  [interface-name f]
  (host :java-proxy interface-name (callback f)))

(defn java/release
  "Let go of a handle. Handles live until released."
  [handle]
  (host :java-release handle))
