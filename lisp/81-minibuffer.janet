# The minibuffer: one prompt system for the palette, binder and wizards,
# drivable by chords, the D-pad, or touch.

(defn normalize-item [x]
  (if (dictionary? x) x {:title (string x) :value x}))

(defn matching-items
  "Space-separated words, any order."
  [m]
  (def words (filter |(not (empty? $)) (string/split " " (string/ascii-lower (m :input)))))
  (filter (fn [item]
            (def hay (string/ascii-lower (string (item :title) " " (get item :detail ""))))
            (all |(string/find $ hay) words))
          (m :items)))

(defn update-matches []
  (when-let [m (st :modal)]
    (put m :matches (matching-items m))
    (put m :sel (clamp (m :sel) 0 (max 0 (- (length (m :matches)) 1))))))

(defn open-modal [m]
  (put st :modal m)
  (update-matches)
  (stop-repeat)
  (put st :prefix nil)
  (when (and (st :ime) (not (st :shown))) (host :show-self))
  (sync-engaged)
  (refresh-panes))

(defn read-choice
  ``(read-choice title items done &opt opts)
  items are strings or {:title :value :detail}. opts: :notes, :free (accept
  typed text that matches nothing), :cancel, :sel.``
  [title items done &opt opts]
  (default opts {})
  (open-modal @{:kind :choice :title title :items (map normalize-item items) :done done
                :input "" :sel (get opts :sel 0) :free (get opts :free)
                :notes (get opts :notes []) :cancel (get opts :cancel)}))

(defn read-text
  "(read-text title initial done &opt opts)"
  [title initial done &opt opts]
  (default opts {})
  (open-modal @{:kind :text :title title :items @[] :done done
                :input (string (or initial "")) :sel 0
                :notes (get opts :notes []) :cancel (get opts :cancel)}))

(defn close-modal []
  (put st :modal nil)
  (sync-engaged)
  (refresh-panes))

(defn modal-cancel []
  (when-let [m (st :modal)]
    (close-modal)
    (when-let [f (m :cancel)] (f))))

(defn modal-accept [&opt index]
  (when-let [m (st :modal)]
    (def chosen
      (if (= :text (m :kind))
        {:value (m :input)}
        (or (get (m :matches) (or index (m :sel)))
            (when (and (m :free) (not (empty? (m :input)))) {:value (m :input)}))))
    (if chosen
      (do
        (close-modal)
        (try ((m :done) (chosen :value))
          ([err] (report-error (m :title) err))))
      (feedback :error))))

(defn modal-move [delta]
  (when-let [m (st :modal)]
    (def n (length (m :matches)))
    (when (> n 0)
      (put m :sel (if (= 1 (math/abs delta))
                    (mod (+ n (m :sel) delta) n)
                    (clamp (+ (m :sel) delta) 0 (- n 1))))
      (feedback :detent))))

(defn minibuffer-input [kind value mods]
  (when-let [m (st :modal)]
    (defn edit [f]
      (put m :input (f (m :input)))
      (put m :sel 0)
      (update-matches))
    (case kind
      :text (edit |(string $ value))
      :op (case value
            :accept (modal-accept)
            :cancel (modal-cancel)
            :space (edit |(string $ " "))
            :back (if (and (= :choice (m :kind)) (empty? (m :input)))
                    (modal-cancel)
                    (edit chop-glyph))
            :prev (modal-move -1)
            :next (modal-move 1)
            :page-up (modal-move -5)
            :page-down (modal-move 5))
      :key (case value
             "DEL" (edit chop-glyph)
             "RET" (modal-accept)
             "ESC" (modal-cancel)
             "g" (when (has-item? mods :ctrl) (modal-cancel)) # C-g, obviously
             "<up>" (modal-move -1)
             "<down>" (modal-move 1)
             "SPC" (edit |(string $ " "))))
    (refresh-panes)))

(defn modal-view
  "rows: how many choices fit. editable: give touch typing a real field."
  [rows &opt editable]
  (def m (st :modal))
  (def items (m :matches))
  (def n (length items))
  (def first-row (clamp (- (m :sel) (div rows 2)) 0 (max 0 (- n rows))))
  (def choice (= :choice (m :kind)))
  [:col {:bg :panel :pad 8 :gap 2}
   [:row {:gap 6}
    (txt (m :title) {:bold true :color :hot :weight 1 :size 14 :lines 2})
    (btn "✕" modal-cancel {:size 12})]
   (map note-line (m :notes))
   (if editable
     [:edit {:text (m :input) :color :text :size 15
             :on-change (fn [v]
                          (put m :input v)
                          (update-matches)
                          (when choice (refresh-panes)))}]
     (txt (string "› " (m :input) "▏") {:mono true :size 15}))
   (seq [i :range [first-row (min n (+ first-row rows))]]
     (def item (in items i))
     (def hot (= i (m :sel)))
     [:button {:text (string (item :title) (if-let [d (get item :detail)] (string "   " d) ""))
               :align :left :size 13 :lines 1 :compact true
               :color (if hot :hot-text :text)
               :bg (if hot :hot :wedge)
               :on-tap |(modal-accept i)}])
   (when (and editable (not choice)) (btn "OK" |(modal-accept)))
   (txt (if choice
          (string "A pick · B back · D-pad move · chords filter"
                  (when (> n rows) (string " · " (+ 1 (m :sel)) "/" n)))
          "X or Menu accept · A space · B erase · View cancel")
        {:size 11 :color :dim})])

(defn cancel-capture []
  (put st :capture nil)
  (sync-engaged)
  (refresh-panes))

(defn capture-view []
  (def cap (st :capture))
  [:col {:bg :panel :pad 8 :gap 4}
   [:row {:gap 6}
    (txt (cap :title) {:bold true :color :hot :weight 1 :size 14 :lines 2})
    (btn "✕" cancel-capture {:size 12})]
   (txt (if-let [c (cap :chord)] (chord-title c) "Perform the chord, then let go")
        {:size 18 :align :center})
   (txt "Hold View+Menu to cancel" {:size 11 :color :dim :align :center})])

(defn pane-header
  "Redefined by the overlay, which puts the wheels with the prompt."
  []
  nil)
