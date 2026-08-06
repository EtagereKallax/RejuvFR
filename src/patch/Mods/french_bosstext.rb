# Traduction des textes d'entree de boss.
# Les entryText sont definis en dur dans Scripts/Rejuv/Definitions/bosstext*.rb
# et affiches directement sans passer par _INTL. On alias bossEntryText pour
# router le texte anglais via _INTL avant l'affichage : le moteur trouvera
# alors la traduction stockee dans messages_fr.dat.
#
# On utilise alias_method (pas def bare) pour :
# - preserver l'implementation originale (accessible via _orig_bossEntryText_fr)
# - eviter les conflits avec des mises a jour du jeu de base qui modifieraient
#   bossEntryText
# - permettre un pattern de cleanup si RejuvFR est retire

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
      # F12-safe : le re-eval de Scripts/Rejuv/Definitions/bosstext*.rb
      # redefinit bossEntryText et efface notre wrapper. On retire l'alias
      # precedent avant de re-aliaser sur la version courante.
      if method_defined?(:_orig_bossEntryText_fr) ||
         private_method_defined?(:_orig_bossEntryText_fr)
        remove_method(:_orig_bossEntryText_fr) rescue nil
      end
      alias_method :_orig_bossEntryText_fr, :bossEntryText
      define_method(:bossEntryText) do |boss|
          entrytext = boss.entryText
          bossPartyIndex = @battle.pbGetOwnerIndex(boss.index)

          return if entrytext.nil? || entrytext == "" ||
                    @entry_message_handled[bossPartyIndex][boss.pokemonIndex] == true
          # Route via _INTL pour recuperer la traduction si disponible.
          entrytext = _INTL(entrytext)
          entrytext = entrytext.gsub(/\\PN/, $Trainer.name)
          karma = $cache.pkmn[boss.pokemon.species, boss.pokemon.form].checkFlag?(:Karma)
          if karma
            pbSEPlay("SFX - Blip", 80, 140)
            pbDisplayPaused(entrytext, color: :karma)
          else
            pbDisplayPaused(entrytext)
          end
          @entry_message_handled[bossPartyIndex][boss.pokemonIndex] = true
      end
    end
  ensure
    $VERBOSE = s
  end
end
