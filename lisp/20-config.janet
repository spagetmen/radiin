# Declarative config. The UI writes it; nobody has to edit it.
#
# Only the user's differences from the generated layout are stored under
# :keymap, so changing a split regenerates everything else around them.

(def config-file "config.jdn")
(def config-version 2)

(defn default-config []
  (deep-copy
    {:version config-version
     :sticks {:left {:n 8 :rot 0 :cx 0 :cy 0 :scale 1}
              :right {:n 8 :rot 0 :cx 0 :cy 0 :scale 1}}
     :tuning {:engage 0.6 :release 0.35 :hysteresis 4 :flick-ms 70 :settle-ms 25
              :rebound-ms 45 :rebound-radius 0.9
              :trigger-press 0.45 :trigger-release 0.25
              :tap-ms 350 :dwell-ms 70 :repeat-delay 380 :repeat-ms 55}
     :behavior {:commit :release :auto-engage true}
     :overlay {:show true :portrait :dock :landscape :float
               :portrait-height 236 :landscape-height 190 :opacity 0.86 :mask-secure true}
     :haptics {:enabled true :gain 1 :phone false
               :detent [22 0.22] :commit [32 0.6] :error [90 0.9]
               :mod [28 0.45] :lock [70 0.6] :engaged [55 0.8]}
     :layout {:mirror true
              :letters "etaoinsrhldcumfpgwybvkxjqz"
              :digits "0123456789"
              :punct ".,'?-!"
              :symbols "/:;\"()_@#$&*+=[]{}<>\\|~`^%"}
     :aliases {}
     :maps {}
     :keymap {}
     :parked []}))

# section, key, title, min, max, step
(def tuning-spec
  [[:tuning :engage "Engage radius" 0.3 0.95 0.01]
   [:tuning :release "Release radius" 0.1 0.8 0.01]
   [:tuning :hysteresis "Boundary hysteresis (°)" 0 20 0.5]
   [:tuning :flick-ms "Flick window (ms)" 0 250 5]
   [:tuning :settle-ms "Sector settle (ms)" 0 150 5]
   [:tuning :rebound-ms "Spring-back lockout (ms)" 0 200 5]
   [:tuning :rebound-radius "Lockout override radius" 0.5 1.2 0.01]
   [:tuning :trigger-press "Trigger press point" 0.1 0.95 0.01]
   [:tuning :trigger-release "Trigger release point" 0.05 0.9 0.01]
   [:tuning :tap-ms "Modifier tap limit (ms)" 120 1000 10]
   [:tuning :dwell-ms "Dwell before commit (engage mode)" 0 300 5]
   [:tuning :repeat-delay "Repeat delay (ms)" 150 1000 10]
   [:tuning :repeat-ms "Repeat interval (ms)" 20 250 5]
   [:haptics :gain "Rumble strength" 0.1 2 0.05]
   [:overlay :portrait-height "Portrait height" 170 360 2]
   [:overlay :landscape-height "Landscape height" 140 320 2]
   [:overlay :opacity "Opacity" 0.2 1 0.02]])

(var config (default-config))
(def history @[])
(def history-limit 40)

(defn merge-config
  "Overlay loaded data on the defaults, dropping values of the wrong shape."
  [base loaded]
  (cond
    (nil? loaded) base
    (nil? base) (deep-copy loaded)
    (dictionary? base)
    (if (dictionary? loaded)
      (do
        (eachp [k v] loaded (put base k (merge-config (get base k) v)))
        base)
      base)
    (indexed? base) (if (indexed? loaded) (deep-copy loaded) base)
    (= (type base) (type loaded)) loaded
    base))

(defn valid-action?
  "Check the shape of an action; actions may come from an imported file."
  [a &opt depth]
  (default depth 0)
  (and (< depth 16)
       (indexed? a)
       (not (empty? a))
       (case (first a)
         :text (string? (get a 1))
         :key (string? (get a 1))
         :mod (has-item? [:ctrl :alt :super :shift] (get a 1))
         :lock (has-item? [:ctrl :alt :super :shift] (get a 1))
         :map (string? (get a 1))
         :mode (string? (get a 1))
         :cmd (string? (get a 1))
         :lisp (string? (get a 1))
         :wait (number? (get a 1))
         :seq (all |(valid-action? $ (+ 1 depth)) (slice a 1))
         false)))

(defn sanitize
  "Force a config into a state the engine can run."
  [c]
  (each [section k _ lo hi] tuning-spec
    (put-in c [section k] (clamp (get-in c [section k]) lo hi)))

  (def t (c :tuning))
  (put t :release (min (t :release) (- (t :engage) 0.05)))
  (put t :trigger-release (min (t :trigger-release) (- (t :trigger-press) 0.05)))

  (each side [:left :right]
    (def s (get-in c [:sticks side]))
    (put s :n (clamp (math/round (s :n)) min-split max-split))
    (put s :rot (clamp (s :rot) -180 180))
    (put s :cx (clamp (s :cx) -0.49 0.49))
    (put s :cy (clamp (s :cy) -0.49 0.49))
    (put s :scale (clamp (s :scale) 0.2 2))
    (when-let [cs (s :centers)]
      (def ok (and (indexed? cs)
                   (= (length cs) (s :n))
                   (all number? cs)
                   (all (fn [i] (all (fn [j] (>= (angle-distance (in cs i) (in cs j)) 15))
                                     (range 0 i)))
                        (range (length cs)))))
      (unless ok (put s :centers nil))))

  (eachp [name m] (c :keymap)
    (if (and (string? name) (dictionary? m))
      (eachp [chord action] m
        (unless (and (string? chord) (or (= action :unbound) (valid-action? action)))
          (put m chord nil)))
      (put-in c [:keymap name] nil)))

  (def stock ((default-config) :haptics))
  (eachp [k v] (c :haptics)
    (when (and (indexed? (get stock k))
               (not (and (indexed? v) (= 2 (length v)) (all number? v))))
      (put-in c [:haptics k] (get stock k))))

  (eachp [raw name] (c :aliases)
    (unless (and (string? name) (not (empty? name))
                 (not (string/find "+" name)) (not (string/find ":" name)))
      (put-in c [:aliases raw] nil)))

  (eachp [name spec] (c :maps)
    (unless (and (string? name) (dictionary? spec)
                 (or (nil? (get spec :parent)) (string? (get spec :parent))))
      (put-in c [:maps name] nil)))

  (put c :parked (filter |(and (dictionary? $) (string? (get $ :map)) (string? (get $ :was))
                               (indexed? (get $ :action)) (valid-action? (get $ :action)))
                         (c :parked)))

  (unless (has-item? [:release :engage] (get-in c [:behavior :commit]))
    (put-in c [:behavior :commit] :release))
  c)

(defn migrate
  "Bring an older config up to date without losing anything of the user's."
  [data version]
  (def out (deep-copy data))
  (put out :version config-version)
  (when (< version 2)
    # Version 1 kept the digits inside :symbols.
    (def layout (get out :layout))
    (when (dictionary? layout)
      (def symbols (get layout :symbols))
      (when (string? symbols)
        (def digit? |(truthy? (string/find $ "0123456789")))
        (put layout :symbols (string/join (filter |(not (digit? $)) (glyphs symbols))))
        (def digits (string/join (filter digit? (glyphs symbols))))
        (when (= 10 (length digits)) (put layout :digits digits)))))
  out)

(defn decode-config
  "Parse config text. It is read as data and never evaluated."
  [text]
  (def data (parse text))
  (unless (dictionary? data) (error "config is not a map"))
  (def version (get data :version 0))
  (unless (and (number? version) (<= version config-version))
    (error "config is from a newer Radiin"))
  (sanitize (merge-config (default-config) (migrate data version))))

(defn encode-config [c]
  (string "# Written by Radiin. Change it from the UI; undo is one chord away.\n"
          (to-jdn c) "\n"))

(defn apply-config
  "Redefined once the engine exists."
  []
  nil)

(defn save-config []
  (host :write config-file (encode-config config)))

(defn load-config []
  (set config (default-config))
  (when-let [text (host :read config-file)]
    (try (set config (decode-config text))
      ([err]
        (host :write (string config-file ".bad") text)
        (report-error "config unreadable, kept as config.jdn.bad" err)))))

(defn change-config
  "The one way to change config: snapshot for undo, mutate, validate, apply, save."
  [f]
  (def before (deep-copy config))
  (try
    (do
      (f config)
      (sanitize config)
      (apply-config)
      (save-config))
    ([err fib]
      (set config before)
      (apply-config)
      (propagate err fib)))
  (array/push history before)
  (when (> (length history) history-limit) (array/remove history 0))
  (run-hooks :config)
  nil)

(defn set-option
  "Set one option by path, e.g. (set-option [:tuning :engage] 0.65)."
  [path value]
  (change-config |(put-in $ path value)))

(defn undo-config []
  (unless (empty? history)
    (set config (array/pop history))
    (apply-config)
    (save-config)
    (run-hooks :config)
    true))
