# Layout generator: any left split x any right split, 4..8 each.
#
# Slots are ranked by an ergonomic guess (cardinals beat diagonals, parallel
# and mirrored pairs beat unrelated ones), then filled in frequency order.
# Letters, digits, symbols and keys never share a plane. Where the two sticks
# are mirror images, so is the layout: every chord works from either hand.
# Nothing here is sacred: redefine `sector-cost` and regenerate.

(def base-holds ["l1" "r1" "l2" "r2" "l3" "r3" "select" "start"])
(def planes
  # [keymap, held buttons], easiest first. 4x4 mirrored needs all ten.
  [["input" []] ["input" ["r2"]] ["input" ["l2"]] ["input" ["l2" "r2"]]
   ["more" []] ["more" ["r2"]] ["more" ["l2"]] ["more" ["l2" "r2"]]
   ["more" ["l1"]] ["more" ["r1"]]])

(defn sector-cost [angle]
  (def t (/ (* angle math/pi) 180))
  (def diagonal (math/sin (* 2 t)))
  (+ (* 0.6 diagonal diagonal)
     (* 0.1 (- 1 (math/cos t)))))

(defn pair-bonus [a b]
  (cond
    (< (angle-distance a b) 12) 0.45
    (< (angle-distance (norm-angle (- 360 a)) b) 12) 0.35
    (< (angle-distance (+ a 180) b) 12) 0.15
    0))

(defn ranked-pairs
  "Every [left right] sector pair, easiest first."
  [lcs rcs]
  (def scored
    (seq [l :range [0 (length lcs)] r :range [0 (length rcs)]]
      (def a (in lcs l))
      (def b (in rcs r))
      (def cost (- (+ (sector-cost a) (sector-cost b)) (pair-bonus a b)))
      [(round-to cost 0.001) l r]))
  (map |[(in $ 1) (in $ 2)] (sort scored)))

(defn nominal-centers
  ``Sector angles before calibration. The layout is built on these, so
  calibrating moves boundaries and never moves a letter.``
  [stick]
  (even-centers (stick :n) (stick :rot)))

(defn mirroring
  ``How sectors reflect between the sticks, as [left->right right->left], or
  nil when mirroring is off or the sticks are not mirror images.``
  [c]
  (def left (get-in c [:sticks :left]))
  (def right (get-in c [:sticks :right]))
  (when (and (get-in c [:layout :mirror]) (= (left :n) (right :n)))
    (def lcs (nominal-centers left))
    (def rcs (nominal-centers right))
    (when (< (last (nearest-center rcs (norm-angle (- 360 (first lcs))))) 1)
      [(map |(first (nearest-center rcs (norm-angle (- 360 $)))) lcs)
       (map |(first (nearest-center lcs (norm-angle (- 360 $)))) rcs)])))

(defn mirror-pair
  "The same gesture with the hands swapped."
  [m [l r]]
  (def [to-right to-left] m)
  [(in to-left r) (in to-right l)])

(defn mirror-chord
  "The twin of a two-stick chord, or nil if it has none."
  [chord &opt c]
  (default c config)
  (def {:btns btns :ls l :rs r} (parse-chord chord))
  (when-let [m (and l r (mirroring c))]
    (when (and (< l (length (first m))) (< r (length (last m))))
      (def twin (chord-id btns ;(mirror-pair m [l r])))
      (unless (= twin chord) twin))))

(def extra-keys
  [[:key "ESC"] [:key "<home>"] [:key "<end>"] [:key "<prior>"] [:key "<next>"]
   [:key "<delete>"] [:key "<insert>"]
   ;(seq [i :range-to [1 12]] [:key (string "<f" i ">")])])

(defn fixed-bindings
  "Everything in the default layout that is not a two-stick chord."
  []
  (deep-copy
    {"global"
     {"l3+r3" [:cmd "input-toggle"]
      "select" [:cmd "overlay-toggle"]
      "select+start" [:cmd "palette"]}

     "input"
     {"a" [:text " "]
      "b" [:key "DEL"]
      "x" [:key "RET"]
      "y" [:key "TAB"]
      "up" [:key "<up>"]
      "down" [:key "<down>"]
      "left" [:key "<left>"]
      "right" [:key "<right>"]
      "l1" [:mod :shift]
      "r1" [:mod :ctrl]
      "l1+r1" [:mod :alt]
      "l1+l2" [:mod :super]
      "l2" [:key "ESC"]
      "r2" [:cmd "clear-state"]
      "l3" [:map "more"]
      "r3" [:cmd "nav-toggle"]
      "start" [:map "leader"]}

     "nav"
     {"a" [:key "RET"]
      "b" [:key "ESC"]}

     "more" {}

     "leader"
     {"a" [:cmd "palette"]
      "b" [:cmd "cancel"]
      "x" [:cmd "bind"]
      "y" [:cmd "macro-record"]
      "up" [:cmd "overlay-layout"]
      "down" [:cmd "keyboard-switch"]
      "left" [:cmd "undo"]
      "right" [:cmd "settings"]
      "l1" [:cmd "tune"]
      "r1" [:cmd "describe-key"]}}))

(defn nav-flicks
  "Single-stick flicks for nav mode, snapped to each split."
  [out lcs rcs]
  (def moves
    [["ls:" lcs ["<up>" "<right>" "<down>" "<left>"]]
     ["rs:" rcs ["<prior>" "C-<right>" "<next>" "C-<left>"]]])
  (each [prefix centers ks] moves
    (eachp [i k] ks
      (put out (string prefix (first (nearest-center centers (* 90 i)))) [:key k]))))

(defn generate-layout
  "Build the complete default keymaps for a config."
  [c]
  (def lcs (nominal-centers (get-in c [:sticks :left])))
  (def rcs (nominal-centers (get-in c [:sticks :right])))
  (def maps (fixed-bindings))
  (nav-flicks (maps "nav") lcs rcs)

  # One slot is one pair, or a pair and its mirror image.
  (def m (mirroring c))
  (def pairs* (map |(tuple ;$) (ranked-pairs lcs rcs)))
  (def slots @[])
  (def slot-of @{})
  (each pair pairs*
    (unless (get slot-of pair)
      (def twin (if m (mirror-pair m pair) pair))
      (put slot-of pair (length slots))
      (put slot-of twin (length slots))
      (array/push slots (if (= twin pair) [pair] [pair twin]))))

  (defn arrange
    ``Which slot each of n items gets. Mirroring must not scramble the sticks:
    an item keeps the chord it has without mirroring, or failing that its
    group on the left stick, or failing that the easiest slot left.``
    [n]
    (def owner (array/new-filled (length slots)))
    (def out (array/new-filled n))
    (defn exact [i] (slot-of (in pairs* i)))
    (defn claim [i s]
      (put owner s i)
      (put out i s))
    (defn seat
      "Find i a slot in its group, shuffling others within theirs if need be."
      [i seen]
      (def [home] (in pairs* i))
      (def group (seq [s :range [0 (length slots)]
                       :when (some |(= home (first $)) (in slots s))]
                   s))
      # Free slots first, then whoever has moved already, then the rarest.
      (defn reluctance [s]
        (if-let [o (in owner s)]
          [(if (= s (exact o)) 2 1) (- o) s]
          [0 0 s]))
      (var seated false)
      (each s (sort-by reluctance group)
        (unless (get seen s)
          (put seen s true)
          (def o (in owner s))
          (when (or (nil? o) (seat o seen))
            (claim i s)
            (set seated true)
            (break))))
      seated)
    (for i 0 n
      (unless (in owner (exact i)) (claim i (exact i))))
    (for i 0 n
      (unless (in out i) (seat i @{})))
    (for i 0 n
      (unless (in out i) (claim i (find-index nil? owner))))
    out)

  (defn texts [s]
    (map |[:text $] (glyphs s)))

  (def layout (c :layout))
  (var plane 0)
  # Each class starts on a fresh plane. Slots left over stay empty for the user.
  (each items [(texts (layout :letters))
               (texts (layout :digits))
               (texts (string (layout :punct) (layout :symbols)))
               extra-keys]
    (var done 0)
    (while (and (< done (length items)) (< plane (length planes)))
      (def [name btns] (in planes plane))
      (def n (min (length slots) (- (length items) done)))
      (def places (arrange n))
      (for i 0 n
        (each [l r] (in slots (in places i))
          (put-in maps [name (chord-id btns l r)] (deep-copy (in items (+ done i))))))
      (+= done n)
      (++ plane)))
  maps)
