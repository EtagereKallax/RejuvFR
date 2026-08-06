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
# SOFT RESET (F12) - VRAI DIAGNOSTIC :
# mkxp-z ne redemarre PAS le VM Ruby sur F12. Il re-eval Scripts.rxdata dans
# le meme process. Consequences :
# - Toutes les classes/methodes definies precedemment restent en memoire.
# - Le re-eval de Scripts.rb re-execute `def pbLoadLanguage ... end`, ce qui
#   ECRASE notre define_method precedent. Notre wrapper est perdu.
# - Notre alias `_orig_pbLoadLanguage_fr` existe encore (pointant vers la
#   version originale de la session 1).
# - Si on skip la reinstallation via `unless method_defined?(:_orig...)`,
#   le hook n'est PAS restaure et FR n'est pas charge apres F12.
#
# Fix : a chaque installation, on retire d'abord l'alias existant puis on
# reinstalle. Cela permet au F12 de reconstruire un hook frais autour de
# la version fraichement redefinie de la methode.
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

# Helper generique : reinstalle un hook fresh, meme apres F12.
# Retire l'alias precedent (qui pointe vers l'ancienne methode) avant de
# re-aliaser sur la methode courante fraichement redefinie.
def rejuvfr_reinstall_hook(mod, method_name, alias_name, &wrapper_body)
  s = $VERBOSE
  $VERBOSE = nil
  begin
    mod.module_eval do
      if method_defined?(alias_name) || private_method_defined?(alias_name)
        remove_method(alias_name) rescue nil
      end
      alias_method(alias_name, method_name)
      define_method(method_name, &wrapper_body)
    end
  ensure
    $VERBOSE = s
  end
end

# Injection immediate. Si Settings.rb est charge ensuite, il ecrasera, mais
# les hooks ci-dessous reinjecteront avant chaque point critique.
rejuvfr_inject_languages

# Helper : log erreur silencieux
def rejuvfr_hook_log(msg)
  File.open("patch/.rejuvfr_updater.log", "a") { |f| f.puts "[RejuvFR #{Time.now}] #{msg}" }
rescue
end

# ---------------------------------------------------------------------------
# Hook 1 : pbSetUpSystem
# Point d'entree UNIQUE au boot. Appelle pbLoadLanguage en interne. En
# hookant ici on garantit que LANGUAGES est reinjecte avant que le systeme
# lise $Settings.language, meme sur F12 rapide.
#
# STRATEGIE HYBRIDE : install synchrone si la methode existe deja (cas F12
# ou reload : Scripts a deja ete evalue), sinon Thread.new + poll (cold boot).
# Le sync install elimine la race F12 completement.
# ---------------------------------------------------------------------------

if defined?(pbSetUpSystem)
  begin
    rejuvfr_reinstall_hook(Object, :pbSetUpSystem, :_orig_pbSetUpSystem_fr) do
      rejuvfr_inject_languages
      _orig_pbSetUpSystem_fr
    end
  rescue => e
    rejuvfr_hook_log("pbSetUpSystem sync install failed: #{e.class}: #{e.message}")
  end
end

Thread.new do
  # Poll rapide - 0.01s * 600 = 6s max
  600.times do
    break if defined?(pbSetUpSystem)
    sleep 0.01
  end
  next unless defined?(pbSetUpSystem)
  # Meme si sync install au-dessus a reussi, on refait (idempotent : le helper
  # remove_method + alias_method assure qu'on wrappe la version la plus recente
  # de la methode, au cas ou un autre script redefinirait pbSetUpSystem apres).
  begin
    rejuvfr_reinstall_hook(Object, :pbSetUpSystem, :_orig_pbSetUpSystem_fr) do
      rejuvfr_inject_languages
      _orig_pbSetUpSystem_fr
    end
  rescue => e
    rejuvfr_hook_log("pbSetUpSystem async install failed: #{e.class}: #{e.message}")
  end
end

# ---------------------------------------------------------------------------
# Hook 2 : pbLoadLanguage (change de langue depuis le menu)
# ---------------------------------------------------------------------------

if defined?(pbLoadLanguage)
  begin
    rejuvfr_reinstall_hook(Object, :pbLoadLanguage, :_orig_pbLoadLanguage_fr) do
      rejuvfr_inject_languages
      _orig_pbLoadLanguage_fr
    end
  rescue => e
    rejuvfr_hook_log("pbLoadLanguage sync install failed: #{e.class}: #{e.message}")
  end
end

Thread.new do
  600.times do
    break if defined?(pbLoadLanguage)
    sleep 0.01
  end
  next unless defined?(pbLoadLanguage)
  begin
    rejuvfr_reinstall_hook(Object, :pbLoadLanguage, :_orig_pbLoadLanguage_fr) do
      rejuvfr_inject_languages
      _orig_pbLoadLanguage_fr
    end
  rescue => e
    rejuvfr_hook_log("pbLoadLanguage async install failed: #{e.class}: #{e.message}")
  end
end

# ---------------------------------------------------------------------------
# Hook 3 : PokemonLoad#pbStartLoadScreen
# Filet de securite pour l'ecran titre.
# ---------------------------------------------------------------------------

if defined?(PokemonLoad) && PokemonLoad.method_defined?(:pbStartLoadScreen)
  begin
    rejuvfr_reinstall_hook(PokemonLoad, :pbStartLoadScreen, :_original_pbStartLoadScreen_fr) do
      rejuvfr_inject_languages
      _original_pbStartLoadScreen_fr
    end
  rescue => e
    rejuvfr_hook_log("pbStartLoadScreen sync install failed: #{e.class}: #{e.message}")
  end
end

Thread.new do
  600.times do
    break if defined?(PokemonLoad) && PokemonLoad.method_defined?(:pbStartLoadScreen)
    sleep 0.01
  end
  next unless defined?(PokemonLoad) && PokemonLoad.method_defined?(:pbStartLoadScreen)
  begin
    rejuvfr_reinstall_hook(PokemonLoad, :pbStartLoadScreen, :_original_pbStartLoadScreen_fr) do
      rejuvfr_inject_languages
      _original_pbStartLoadScreen_fr
    end
  rescue => e
    rejuvfr_hook_log("pbStartLoadScreen async install failed: #{e.class}: #{e.message}")
  end
end
