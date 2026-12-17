# Declarative GUI.
#
# A view is data: [tag props children...]
#   :col :row :scroll :text :button :edit :slider :check :space :canvas
# Functions in :on-* props become ids; Android reports them back as `ui` events.
# Children may be nil or lists of nodes. A nil child keeps its position, so
# conditional nodes never shift their siblings (and steal their focus).

(def theme
  @{:bg "#FF0F1216" :panel "#FF181D23" :wedge "#FF222933" :wedge-alt "#FF283140"
    :edge "#FF0F1216" :hot "#FFFFB454" :hot-text "#FF14100A"
    :text "#FFE6EAF0" :dim "#FF7D8896" :faint "#FF4A5460"
    :left "#FF6FC2FF" :right "#FF8BE39A" :warn "#FFFFD166" :error "#FFFF6B6B"
    :clear "#00000000"})

(defn color [k]
  (get theme k k))

(defn with-alpha [c alpha]
  (def hex (color c))
  (string "#" (string/format "%02X" (math/round (* 255 (clamp alpha 0 1)))) (string/slice hex 3)))

(def level-color {:info :dim :warn :warn :error :error})

(defn node? [x]
  (and (indexed? x) (not (empty? x)) (keyword? (first x))))

(def surface-handlers @{})

(defn prepare-tree
  "Flatten children and swap handler functions for ids."
  [surface tree]
  (def handlers @{})
  (var serial 0)
  (defn walk [node]
    (def props @{})
    (eachp [k v] (get node 1 {})
      (put props k
           (cond
             (function? v) (let [id (string surface "#" (++ serial))]
                             (put handlers id v)
                             id)
             (and (has-item? [:color :bg] k) (keyword? v)) (color v)
             v)))
    (def kids @[])
    (defn add [x]
      (cond
        (not x) (array/push kids [:none @{} @[]])
        (node? x) (array/push kids (walk x))
        (indexed? x) (each y x (add y))
        (errorf "not a view node: %q" x)))
    (each child (array/slice (array ;node) (min 2 (length node))) (add child))
    [(first node) props kids])
  (def out (walk tree))
  (put surface-handlers surface handlers)
  out)

(defn ui-event [id value]
  (def cut (string/find "#" id))
  (when cut
    (when-let [f (get-in surface-handlers [(string/slice id 0 cut) id])]
      (if (nil? value) (f) (f value)))))

(defn show-surface
  ``Render a tree on a surface. spec :kind is :ime, :pane or :overlay
  (:gravity :top/:center/:bottom, :touch bool).``
  [id spec tree]
  (host :surface id spec (prepare-tree id tree)))

(defn close-surface [id]
  (put surface-handlers id nil)
  (host :surface-close id))

# ---- shorthands

(defn txt [s &opt props]
  [:text (merge {:text (string s) :color :text :size 15} (or props {}))])

(defn heading [s]
  (txt s {:size 13 :bold true :color :hot :pad 4}))

(defn btn [title f &opt props]
  [:button (merge {:text title :on-tap f :color :text :bg :wedge :size 14} (or props {}))])

(defn note-line [n]
  (txt (n :text) {:color (level-color (n :level)) :size 12}))

# ---- panes

(def panes @{})
(def open-panes @{})

(defn define-pane
  "(define-pane \"name\" \"Title\" render-fn). render-fn returns a tree."
  [name title render]
  (put panes name {:title title :render render}))

(defn pane-header
  "Redefined by the minibuffer, so prompts also show inside panes."
  []
  nil)

(defn render-pane [name]
  (when-let [{:title title :render render} (get panes name)]
    (def body
      (try (render)
        ([err] (txt (string "Pane error: " err) {:color :error}))))
    (show-surface (string "pane:" name) {:kind :pane :title title}
                  [:col {:bg :bg :fill true :pad 12 :gap 8}
                   (txt title {:size 22 :bold true})
                   [:col {} (pane-header)]
                   [:scroll {:weight 1} [:col {:gap 6} body]]])))

(defn open-pane
  "Open a pane by name. Works from any macro, over any app."
  [name]
  (unless (get panes name) (errorf "no pane named %s" name))
  (put open-panes name true)
  (render-pane name)
  (host :pane-front name))

(defn close-pane [name]
  (put open-panes name nil)
  (close-surface (string "pane:" name)))

(defn render-panes []
  (eachk name (table/clone open-panes) (render-pane name)))

# ---- popups and overlays

(defn popup
  "A floating card over any app. Falls back to a toast without overlay permission."
  [title body &opt ms]
  (if (can-overlay?)
    (do
      (show-surface "popup" {:kind :overlay :gravity :center :touch true}
                    [:col {:bg :panel :pad 16 :gap 8 :radius 14}
                     (txt title {:bold true :color :hot})
                     (if (node? body) body (txt body))
                     (btn "Close" |(close-surface "popup"))])
      (when ms (after ms |(close-surface "popup"))))
    (toast (string title ": " (if (node? body) "(needs overlay permission)" body)))))
