# Traduction des textes d'entree de boss.
# Les entryText sont definis en dur dans Scripts/Rejuv/Definitions/bosstext*.rb
# et affiches directement sans passer par _INTL. On enveloppe bossEntryText
# pour router le texte anglais via _INTL avant l'affichage : le moteur trouvera
# alors la traduction stockee dans messages_fr.dat.
#
# -----------------------------------------------------------------------------
# CORRECTIF v1.1.40 - crash sur TOUS les combats de boss en 14.0.24
# -----------------------------------------------------------------------------
# Jusqu'en v1.1.39 ce fichier ne deleguait PAS a l'original : il recopiait le
# corps complet de bossEntryText tel qu'il etait en 14.0.17, uniquement pour
# glisser un appel a _INTL au milieu. La copie manipulait directement l'etat
# interne du combat :
#
#   @entry_message_handled[bossPartyIndex][boss.pokemonIndex]
#
# En 14.0.24 le jeu a restructure ce suivi. Scripts/PokemonBossBattle.rb:48
# utilise desormais :
#
#   @handled_opp_messages[bossPartyIndex][:boss].include?(boss.pokemonIndex)
#
# (initialise dans Scripts/Battle.rb:257-259, expose par attr_accessor
# Scripts/Battle.rb:86). La variable @entry_message_handled n'existe plus
# NULLE PART dans le jeu : un grep recursif sur Scripts/ ne renvoie aucune
# occurrence. Elle valait donc nil, et nil[bossPartyIndex] levait
# NoMethodError des qu'un texte d'entree devait s'afficher, soit a chaque
# combat de boss.
#
# Pourquoi ca ne se voyait pas en test : Ruby court-circuite le ||. Sur un
# Pokemon sauvage boss.entryText vaut nil (Scripts/Battler.rb:623), donc
# "return if entrytext.nil? || ..." sortait sur le premier operande et la
# ligne cassee n'etait jamais evaluee. Un test en combat sauvage passe, un
# combat de boss plante. C'est exactement l'ecart entre "chez moi ca marche"
# et les crashs signales par les joueurs.
#
# Correctif de fond : on ne reimplemente plus rien. On traduit la donnee
# d'entree, on delegue a l'original, puis on restaure. Le mod ne touche donc
# plus jamais a l'etat interne du moteur et une future restructuration du jeu
# ne peut plus casser ce hook.
#
# La restauration n'est pas cosmetique : Scripts/Battle.rb:4399 et :4453 font
#   bossEntryText(@battlers[3]) if @battlers[1].entryText != @battlers[3].entryText
# et :4379 / :4512 testent "entryText != nil". Laisser une valeur traduite en
# place modifierait ces comparaisons. On rend donc l'objet exactement dans
# l'etat ou on l'a trouve.
#
# On conserve alias_method (pas un def nu) pour preserver l'implementation
# originale, rester compatible avec une mise a jour du jeu, et permettre un
# retrait propre de RejuvFR.

Thread.new do
  600.times do
    # bossEntryText est defini au top-level (methode Object)
    break if defined?(bossEntryText) || Object.method_defined?(:bossEntryText) ||
             Object.private_method_defined?(:bossEntryText)
    sleep 0.01
  end
  next unless Object.method_defined?(:bossEntryText) ||
              Object.private_method_defined?(:bossEntryText) ||
              defined?(bossEntryText)
  s = $VERBOSE
  $VERBOSE = nil
  begin
    Object.class_eval do
      # F12-safe : bossEntryText est defini dans Scripts/PokemonBossBattle.rb,
      # qui fait partie de SCRIPTS. SCRIPTS est re-evalue AVANT patch/Mods, donc
      # a l'installation bossEntryText est bien la methode d'origine fraiche et
      # on peut re-aliaser dessus sans risque.
      #
      # Garde-fou v1.1.40 : on refuse tout de meme de capturer une methode qui
      # vient deja d'un fichier du mod. Depuis que ce wrapper DELEGUE a l'alias
      # (au lieu de reimplementer le corps), capturer un wrapper refermerait la
      # chaine sur elle-meme et donnerait un SystemStackError. Le cas peut
      # survenir si deux threads d'installation s'entrelacent : l'installation
      # se fait dans un Thread.new, et un F12 declenche dans les premieres
      # secondes peut faire tourner le thread de la session precedente apres
      # celui de la nouvelle. Meme logique que les deux hooks Scene_Map#update.
      _rejuvfr_a = method_defined?(:_orig_bossEntryText_fr) ||
                   private_method_defined?(:_orig_bossEntryText_fr)
      _rejuvfr_loc = (instance_method(:bossEntryText).source_location rescue nil)
      _rejuvfr_mine = !_rejuvfr_loc.nil? &&
                      !(_rejuvfr_loc[0].to_s =~ /french_|rejuvfr/i).nil?
      unless _rejuvfr_a && _rejuvfr_mine
        remove_method(:_orig_bossEntryText_fr) rescue nil if _rejuvfr_a
        alias_method :_orig_bossEntryText_fr, :bossEntryText
      end
      define_method(:bossEntryText) do |boss|
        original = nil
        restaurer = false
        begin
          original = boss.entryText
          if original.is_a?(String) && !original.empty?
            traduit = _INTL(original)
            if traduit.is_a?(String) && !traduit.empty? && traduit != original
              boss.entryText = traduit
              restaurer = true
            end
          end
        rescue Exception
          # Traduction impossible : on laisse le texte anglais plutot que de
          # faire echouer l'affichage du combat.
          restaurer = false
        end
        begin
          _orig_bossEntryText_fr(boss)
        ensure
          begin
            boss.entryText = original if restaurer
          rescue Exception
          end
        end
      end
    end
  ensure
    $VERBOSE = s
  end
end
