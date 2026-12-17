# Sectors and chords.
#
# A chord is a canonical string: held buttons, then left sector, then right,
# e.g. "l1+r2+ls:6+rs:1". Angles are degrees, 0 = up, clockwise.

(def min-split 4)
(def max-split 8)

(def button-order ["l1" "r1" "l2" "r2" "l3" "r3" "select" "start" "guide"
                   "m1" "m2" "up" "down" "left" "right" "a" "b" "x" "y"])

(def button-names
  {"l1" "L1" "r1" "R1" "l2" "L2" "r2" "R2" "l3" "L3" "r3" "R3"
   "select" "View" "start" "Menu" "guide" "Guide" "m1" "M1" "m2" "M2"
   "up" "D↑" "down" "D↓" "left" "D←" "right" "D→"
   "a" "A" "b" "B" "x" "X" "y" "Y"})

(defn button-name [b]
  (get button-names b b))

(defn sort-buttons [bs]
  (def n (length button-order))
  (sort-by |(tuple (or (index-of $ button-order) n) $) (array ;bs)))

(defn chord-id [btns ls rs]
  (def parts (sort-buttons btns))
  (when ls (array/push parts (string "ls:" ls)))
  (when rs (array/push parts (string "rs:" rs)))
  (string/join parts "+"))

(defn parse-chord
  "chord string -> {:btns [...] :ls n :rs n}"
  [id]
  (def btns @[])
  (var ls nil)
  (var rs nil)
  (unless (empty? id)
    (each part (string/split "+" id)
      (cond
        (string/has-prefix? "ls:" part) (set ls (scan-number (string/slice part 3)))
        (string/has-prefix? "rs:" part) (set rs (scan-number (string/slice part 3)))
        (array/push btns part))))
  @{:btns btns :ls ls :rs rs})

(defn norm-angle [a]
  (mod (+ 360 (mod a 360)) 360))

(defn angle-distance [a b]
  (def d (mod (math/abs (- a b)) 360))
  (if (> d 180) (- 360 d) d))

(defn signed-delta
  "Smallest rotation from a to b."
  [a b]
  (def d (norm-angle (- b a)))
  (if (> d 180) (- d 360) d))

(defn even-centers [n &opt rot]
  (default rot 0)
  (seq [i :range [0 n]] (norm-angle (+ rot (/ (* 360 i) n)))))

(defn centers-of
  "Sector centers of a stick config: calibrated if present, otherwise generated."
  [stick]
  (def custom (get stick :centers))
  (if (and (indexed? custom) (= (length custom) (stick :n)))
    custom
    (even-centers (stick :n) (stick :rot))))

(defn nearest-center [centers angle]
  (var best 0)
  (var best-d 361)
  (eachp [i c] centers
    (def d (angle-distance c angle))
    (when (< d best-d) (set best i) (set best-d d)))
  [best best-d])

(defn sector-bounds
  "[start sweep] of a sector, whose edges fall midway to its neighbors."
  [centers i]
  (def c (in centers i))
  (var cw 360)
  (var ccw 360)
  (eachp [j o] centers
    (unless (= i j)
      (def d (norm-angle (- o c)))
      (set cw (min cw d))
      (set ccw (min ccw (- 360 d)))))
  [(norm-angle (- c (/ ccw 2))) (/ (+ cw ccw) 2)])

(def compass
  # angle, axis suffix: "LY-" is left stick up, "RX-Y+" right stick down-left
  [[0 "Y-"] [45 "X+Y-"] [90 "X+"] [135 "X+Y+"]
   [180 "Y+"] [225 "X-Y+"] [270 "X-"] [315 "X-Y-"]])

(defn sector-name
  "LY-, RX-Y+, or L72° where the split has no axis-aligned name."
  [side angle]
  (def prefix (if (= side :left) "L" "R"))
  (var found nil)
  (each [a suffix] compass
    (when (<= (angle-distance a angle) 8) (set found suffix)))
  (if found
    (string prefix found)
    (string prefix (math/round (norm-angle angle)) "°")))

(def arrows ["↑" "↗" "→" "↘" "↓" "↙" "←" "↖"])

(defn arrow-of [angle]
  (in arrows (mod (math/round (/ (norm-angle angle) 45)) 8)))

(defn polar
  "Screen point at angle and radius around cx, cy."
  [cx cy r angle]
  (def t (/ (* angle math/pi) 180))
  [(+ cx (* r (math/sin t))) (- cy (* r (math/cos t)))])

(defn vector-angle [x y]
  (norm-angle (/ (* 180 (math/atan2 x (- y))) math/pi)))

(defn vector-length [x y]
  (math/sqrt (+ (* x x) (* y y))))
