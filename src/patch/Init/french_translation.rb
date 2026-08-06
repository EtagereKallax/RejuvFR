# =============================================================================
# Traduction francaise non-officielle de Pokemon Rejuvenation 14.0
# =============================================================================
# Note technique : Rejuvenation charge Scripts/Rejuv/Settings.rb DEUX fois
# (une fois dans INIT, une fois dans SCRIPTS). Definir LANGUAGES directement
# au chargement de ce script (comme documente dans .translation.txt) ne
# suffit donc pas : le second chargement de Settings.rb reinitialise
# LANGUAGES a {} apres notre code.
#
# On installe des hooks :
# 1. pbSetUpSystem : appele une seule fois au boot, appelle pbLoadLanguage
#    en interne. Notre wrapper reinjecte LANGUAGES avant.
# 2. pbLoadLanguage : appele aussi quand on change de langue depuis le menu.
#    Notre wrapper reinjecte aussi.
# 3. PokemonLoad#pbStartLoadScreen : filet de securite pour l'ecran titre.
#
# SOFT RESET (F12) :
# - mkxp-z relance le VM Ruby depuis zero apres un F12.
# - patch/Init/*.rb est ree-eval, puis Scripts base charges, puis patch/Mods/*.rb.
# - Au premier boot cold, les Threads finissent leur sleep-loop avant que
#   pbLoadLanguage soit appele. Sur F12 (tout est en cache), le jeu va plus
#   vite et les Threads peuvent perdre la race -> FR pas charge apres F12.
# - Fix : installer les hooks des que la methode target est presente
#   (poll rapide 0.01s au lieu de 0.1s), et surtout hooker pbSetUpSystem
#   qui est LE point d'entree unique du boot.
# =============================================================================

unless defined?(FR_LANGUAGES)
  FR_LANGUAGES = {
    "English"  => nil,
    "Francais" => "patch/messages_fr.dat",
  }.freeze
end

def rejuvfr_inject_languages
  return if Object.const_defined?(:LANGUAGES) && LANGUAGES == FR_LANGUAGES
  s = $VERBOSE
  $VERBOSE = nil
  Object.send(:remove_const, :LANGUAGES) if Object.const_defined?(:LANGUAGES)
  Object.const_set(:LANGUAGES, FR_LANGUAGES.dup)
  $VERBOSE = s
end

# Injection immediate. Si Settings.rb est charge ensuite, il ecrasera, mais
# les hooks ci-dessous reinjecteront avant chaque point critique.
rejuvfr_inject_languages

# ---------------------------------------------------------------------------
# Hook 1 : pbSetUpSystem
# Point d'entree UNIQUE au boot. Appelle pbLoadLanguage en interne. En
# hookant ici on garantit que LANGUAGES est reinjecte avant que le systeme
# lise $Settings.language, meme sur F12 rapide.
# ---------------------------------------------------------------------------

Thread.new do
  # Poll rapide - 0.01s * 300 = 3s max
  300.times do
    break if defined?(pbSetUpSystem)
    sleep 0.01
  end
  next unless defined?(pbSetUpSystem)
  s = $VERBOSE
  $VERBOSE = nil
  Object.class_eval do
    unless private_method_defined?(:_orig_pbSetUpSystem_fr) ||
           method_defined?(:_orig_pbSetUpSystem_fr)
      alias_method :_orig_pbSetUpSystem_fr, :pbSetUpSystem
      define_method(:pbSetUpSystem) do
        rejuvfr_inject_languages
        _orig_pbSetUpSystem_fr
      end
    end
  end
  $VERBOSE = s

  # Si pbSetUpSystem a deja ete appele avant que notre hook soit installe
  # (soft reset F12 tres rapide), on force un pbLoadLanguage tout de suite.
  begin
    if defined?(pbLoadLanguage) &&
       defined?($Settings) && $Settings &&
       $Settings.respond_to?(:language)
      rejuvfr_inject_languages
      pbLoadLanguage
    end
  rescue NameError
    # Cas benin
  rescue => e
    begin
      File.open("patch/.rejuvfr_updater.log", "a") do |f|
        f.puts "[RejuvFR #{Time.now}] force pbLoadLanguage failed: #{e.class}: #{e.message}"
        (e.backtrace || []).first(5).each { |l| f.puts "  #{l}" }
      end
    rescue
    end
  end
end

# ---------------------------------------------------------------------------
# Hook 2 : pbLoadLanguage (change de langue depuis le menu)
# ---------------------------------------------------------------------------

Thread.new do
  300.times do
    break if defined?(pbLoadLanguage)
    sleep 0.01
  end
  next unless defined?(pbLoadLanguage)
  s = $VERBOSE
  $VERBOSE = nil
  Object.class_eval do
    unless private_method_defined?(:_orig_pbLoadLanguage_fr) ||
           method_defined?(:_orig_pbLoadLanguage_fr)
      alias_method :_orig_pbLoadLanguage_fr, :pbLoadLanguage
      define_method(:pbLoadLanguage) do
        rejuvfr_inject_languages
        _orig_pbLoadLanguage_fr
      end
    end
  end
  $VERBOSE = s
end

# ---------------------------------------------------------------------------
# Hook 3 : PokemonLoad#pbStartLoadScreen
# Filet de securite pour l'ecran titre.
# ---------------------------------------------------------------------------

Thread.new do
  300.times do
    break if defined?(PokemonLoad) && PokemonLoad.instance_methods.include?(:pbStartLoadScreen)
    sleep 0.01
  end
  next unless defined?(PokemonLoad) && PokemonLoad.instance_methods.include?(:pbStartLoadScreen)
  s = $VERBOSE
  $VERBOSE = nil
  PokemonLoad.class_eval do
    unless instance_methods(false).include?(:_original_pbStartLoadScreen_fr)
      alias_method :_original_pbStartLoadScreen_fr, :pbStartLoadScreen
      define_method(:pbStartLoadScreen) do
        rejuvfr_inject_languages
        _original_pbStartLoadScreen_fr
      end
    end
  end
  $VERBOSE = s
end
