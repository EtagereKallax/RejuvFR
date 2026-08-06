# Traduction des Succes (Achievements).
#
# PROBLEME
# Scripts/Rejuv/Achievements/Achievements.rb definit un hash top-level via
# achievementText() qui retourne { :steps => { :name => "Tired Feet",
# :description => "Walk around the world.", ... }, ... } au CHARGEMENT du
# script Ruby. A ce moment, messages_fr.dat n'est pas prete -> _INTL
# renverrait l'anglais si on l'appelait. Mais surtout, la function
# n'utilise PAS _INTL du tout : les strings sont litterales et sont lues
# directement par la UI Achievements.
#
# Notre fallback runtime ne peut donc rien voir : aucun lookup n'a lieu.
#
# SOLUTION
# On monkey-patche achievementText() pour retourner un hash traduit au FR.
# Traductions inline, pas via messages_fr.dat (evite un aller-retour).
# Cohabite avec la version EN si le joueur switch de langue (voir
# selection selon $Settings.language).

REJUVFR_ACHIEVEMENTS_FR = {
  :steps => {
    :name => "Pieds Fatigues",
    :description => "Marcher a travers le monde."
  },
  :pokemonCaught => {
    :name => "Attrapez-les Tous",
    :description => "Capturer des Pokemon."
  },
  :encounters => {
    :name => "Courir dans les Hautes Herbes",
    :description => "Croiser des Pokemon sauvages."
  },
  :trainerBattles => {
    :name => "La Bagarre au Quotidien",
    :description => "Livrer des combats de Dresseurs."
  },
  :itemsUsed => {
    :name => "Les Objets, c'est Pratique",
    :description => "Utiliser des objets."
  },
  :itemsBought => {
    :name => "Achats de Fournitures",
    :description => "Acheter des objets."
  },
  :itemsSold => {
    :name => "Vendeur",
    :description => "Vendre des objets."
  },
  :itemsFound => {
    :name => "Chercheur de Tresors",
    :description => "Trouver des objets dans des Poke Ball."
  },
  :movesUsed => {
    :name => "Feroces Combats",
    :description => "Utiliser des capacites en combat."
  },
  :itemsUsedBattle => {
    :name => "Entretien en Combat",
    :description => "Utiliser des objets en combat."
  },
  :shiniesCaught => {
    :name => "Traqueur de Chromatiques",
    :description => "Capturer des Pokemon chromatiques."
  },
  :eggsHatched => {
    :name => "Baby-boomer",
    :description => "Faire eclore des OEufs."
  },
  :pokemonEvolved => {
    :name => "Efforts Fructueux",
    :description => "Faire evoluer des Pokemon."
  },
  :pokemonEvolvedStone => {
    :name => "C'est une pierre, Luigi",
    :description => "Faire evoluer des Pokemon avec une pierre d'evolution."
  },
  :itemsPickup => {
    :name => "Eboueur",
    :description => "Recuperer des objets via Ramassage."
  },
  :maxFriendship => {
    :name => "L'Amitie, c'est Magique",
    :description => "Atteindre 255 de Bonheur avec un Pokemon."
  }
}.freeze

# Traduction des messages hardcodes (interpolation Ruby "Achievement
# Reached!\n#{name} (Level #{lvl})\nAP earned: #{reward}").
# On hook pbMessage + LocationWindow.new pour reecrire ces patterns au
# moment de l'affichage.

def rejuvfr_translate_achievement_popup(text)
  return text unless text.is_a?(String)
  return text unless text.include?("Achievement Reached!") ||
                     text.include?("AP earned:") ||
                     text.include?("(Level ")
  # Check FR mode
  is_fr = false
  begin
    if defined?(LANGUAGES) && defined?($Settings) && $Settings
      langname = LANGUAGES.keys[$Settings.language]
      is_fr = langname && langname.to_s.downcase.start_with?("franc")
    end
  rescue
    is_fr = false
  end
  return text unless is_fr
  t = text.dup
  t = t.gsub("Achievement Reached!", "Succes debloque !")
  t = t.gsub(/AP earned:\s*/, "PA gagnes : ")
  t = t.gsub(/\(Level (\d+)\)/, "(Niveau \\1)")
  t
end

# Hook : remplace le hash retourne par achievementText.
# On garde la version EN accessible via ORIG pour permettre EN <-> FR switch.

def rejuvfr_install_achievements_hook
  return unless defined?(achievementText)

  s = $VERBOSE
  $VERBOSE = nil

  # Snapshot de la version EN (on preserve la 1re version vue,
  # meme apres F12 - c'est la source de verite anglaise).
  # ||= important : ne pas ecraser un snapshot fait par une session
  # precedente avec la version deja wrappee.
  $_rejuvfr_achievements_en ||= achievementText.dup

  Object.class_eval do
    if method_defined?(:_orig_achievementText_fr) ||
       private_method_defined?(:_orig_achievementText_fr)
      remove_method(:_orig_achievementText_fr) rescue nil
    end
    alias_method :_orig_achievementText_fr, :achievementText
    define_method(:achievementText) do
      is_fr = false
      begin
        if defined?(LANGUAGES) && defined?($Settings) && $Settings
          langname = LANGUAGES.keys[$Settings.language]
          is_fr = langname && langname.to_s.downcase.start_with?("franc")
        end
      rescue
        is_fr = false
      end
      return _orig_achievementText_fr unless is_fr

      merged = _orig_achievementText_fr.dup
      REJUVFR_ACHIEVEMENTS_FR.each do |key, fr_vals|
        if merged[key].is_a?(Hash)
          en = merged[key]
          merged[key] = en.merge(fr_vals)
        end
      end
      merged
    end
  end

  $VERBOSE = s
end

rejuvfr_install_achievements_hook rescue nil

Thread.new do
  1200.times do
    break if defined?(achievementText)
    sleep 0.01
  end
  rejuvfr_install_achievements_hook rescue nil
end

# Hook LocationWindow.new (utilise pour l'affichage in-game du popup)
# Le popup "Achievement Reached!" passe TOUJOURS par LocationWindow.new
# lorsque le spriteset est actif, et par pbMessage sinon. On evite
# de hooker pbMessage globalement (trop invasif) : le popup fallback
# pbMessage n'est declenche que quand le spriteset est nil ce qui
# est rare. On accepte cette limite.


def rejuvfr_install_locationwindow_hook
  return unless defined?(LocationWindow) && LocationWindow.respond_to?(:new)
  s = $VERBOSE
  $VERBOSE = nil
  LocationWindow.singleton_class.class_eval do
    if method_defined?(:_orig_new_frach) || private_method_defined?(:_orig_new_frach)
      remove_method(:_orig_new_frach) rescue nil
    end
    alias_method :_orig_new_frach, :new
    define_method(:new) do |*args, &block|
      args = args.map { |a| a.is_a?(String) ? rejuvfr_translate_achievement_popup(a) : a }
      _orig_new_frach(*args, &block)
    end
  end
  $VERBOSE = s
end

rejuvfr_install_locationwindow_hook rescue nil

Thread.new do
  1200.times do
    break if defined?(LocationWindow) && LocationWindow.respond_to?(:new)
    sleep 0.01
  end
  rejuvfr_install_locationwindow_hook rescue nil
end
