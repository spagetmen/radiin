# Radiin core utilities.
#
# Every file in lisp/ is evaluated in order into ONE environment with late
# binding on: redefine any function from init.janet or the REPL and every
# caller sees the new definition immediately. Yes, like Emacs.

(def root-env (curenv))

(defn host
  "Call the Android host. Everything Radiin does to the outside world goes through here."
  [op & args]
  (rd/host op ;args))

(defn now
  "Monotonic milliseconds, on the same clock as input events."
  []
  (rd/uptime))

# ---- data

(defn deep-copy
  "Mutable deep copy. Unlike `thaw`, strings stay strings."
  [x]
  (case (type x)
    :table (tabseq [[k v] :pairs x] k (deep-copy v))
    :struct (tabseq [[k v] :pairs x] k (deep-copy v))
    :array (map deep-copy x)
    :tuple (map deep-copy x)
    x))

(defn has-item? [xs x]
  (not (nil? (index-of x xs))))

(defn without
  "xs minus every element of ys."
  [xs ys]
  (filter |(not (has-item? ys $)) xs))

(defn clamp [x lo hi]
  (min hi (max lo x)))

(defn round-to [x step]
  (* step (math/round (/ x step))))

(defn glyphs
  "Split a UTF-8 string into its code points."
  [s]
  (def out @[])
  (var i 0)
  (while (< i (length s))
    (var j (+ i 1))
    (while (and (< j (length s)) (= 0x80 (band 0xC0 (in s j)))) (++ j))
    (array/push out (string/slice s i j))
    (set i j))
  out)

(defn chop-glyph [s]
  (def g (glyphs s))
  (if (empty? g) "" (string/join (array/slice g 0 (- (length g) 1)))))

(defn truncate [s n]
  (def g (glyphs s))
  (if (<= (length g) n) s (string (string/join (array/slice g 0 (- n 1))) "…")))

(defn to-jdn
  "Print plain data with sorted keys, so saved config diffs cleanly."
  [x &opt indent]
  (default indent "")
  (def deeper (string indent " "))
  (case (type x)
    :nil "nil"
    :boolean (string x)
    :number (if (= x (math/floor x)) (string/format "%.0f" x) (string/format "%.10g" x))
    :keyword (string ":" x)
    :string (string/format "%j" x)
    :buffer (string/format "%j" (string x))
    :array (string "[" (string/join (map |(to-jdn $ deeper) x) " ") "]")
    :tuple (string "[" (string/join (map |(to-jdn $ deeper) x) " ") "]")
    (if (dictionary? x)
      (if (empty? x)
        "{}"
        (string "{"
                (string/join (seq [k :in (sort (keys x))]
                               (string (to-jdn k deeper) " " (to-jdn (get x k) deeper)))
                             (string "\n" deeper))
                "}"))
      (errorf "cannot save a %v" (type x)))))

# ---- callbacks and timers

(def callbacks @{})
# Notifications outlive the process, so ids must not repeat in the next one.
(var callback-serial
  (let [b (os/cryptorand 3)] (* 64 (+ 1 (in b 0) (* 256 (in b 1)) (* 65536 (in b 2))))))

(defn callback
  "Register a function and return an id that can cross to Android."
  [f]
  (def id (++ callback-serial))
  (put callbacks id f)
  id)

(defn release-callback [id]
  (put callbacks id nil))

(defn run-callback [id & args]
  (when-let [f (get callbacks id)] (f ;args)))

(def timers @{})
(var timer-serial 0)

(defn after
  "Run f in ms milliseconds. Returns an id for `cancel-timer`. Use this, never os/sleep."
  [ms f]
  (def id (++ timer-serial))
  (put timers id f)
  (host :timer id (max 0 ms))
  id)

(defn cancel-timer [id]
  (when (and id (get timers id))
    (put timers id nil)
    (host :timer-cancel id))
  nil)

(defn fire-timer [id]
  (when-let [f (get timers id)]
    (put timers id nil)
    (f)))

# ---- hooks and commands

(def hooks @{})

(defn add-hook
  "Run f on a hook: :boot :editor :mode :action :sector :config :engaged :pane-hidden :pane-closed."
  [hook f]
  (unless (get hooks hook) (put hooks hook @[]))
  (def fs (get hooks hook))
  (unless (has-item? fs f) (array/push fs f))
  f)

(defn remove-hook [hook f]
  (when-let [fs (get hooks hook)]
    (put hooks hook (without fs [f]))))

(defn report-error
  "Redefined by the engine once there is somewhere to show it."
  [where err]
  (host :log (string where ": " err)))

(defn run-hooks [hook & args]
  (each f (array/slice (get hooks hook @[]))
    (try (f ;args)
      ([err] (report-error (string "hook " hook) err)))))

(def commands @{})

(defn register-command [name doc f]
  (put commands name @{:doc doc :f f}))

(defmacro defcmd
  "Define a command: bindable to any chord and listed in the palette."
  [name doc params & body]
  ~(,register-command ,(string name) ,doc (fn ,params ,;body)))

(defn run-command [name & args]
  (if-let [c (get commands (string name))]
    ((c :f) ;args)
    (errorf "no command named %s" name)))

# ---- evaluation

(defn lisp-eval
  "Evaluate every form in source inside the Radiin environment."
  [source &opt where]
  (default where "eval")
  (var result nil)
  (each form (parse-all source)
    (def compiled (compile form root-env where))
    (unless (function? compiled)
      (errorf "%s: %s" where (get compiled :error)))
    (set result (compiled)))
  result)
