# =============================================================================
# RejuvFR - Rapport de diagnostic joueur
# =============================================================================
# PROBLEME QUE CE FICHIER RESOUD
#
# Quand un joueur signale "le mod fait crasher le jeu", le developpeur n'a
# aucun moyen de savoir ce qui s'est passe. Le jeu ecrit bien un errorlog.txt
# (via logError dans Scripts/ScriptLoader.rb) mais ce fichier ne contient que
# la classe de l'exception, son message, et 25 lignes de backtrace tronquees.
#
# Il ne dit PAS :
#   - quelle version de RejuvFR est installee,
#   - quels fichiers du mod sont reellement presents et de quelle taille
#     (un messages_fr.dat tronque par un antivirus ou un unzip partiel est
#     invisible autrement),
#   - quelle langue est active et quel index est stocke dans Settings.dat,
#   - sur quelle plateforme tourne le joueur (Windows / JoiPlay / Kirin /
#     Linux / macOS),
#   - et surtout l'etat REEL de la chaine de hooks. C'est le suspect
#     historique numero un du mod : les SystemStackError corriges en v1.1.35
#     et v1.1.38 venaient tous d'un chainage alias_method casse. Sans voir
#     quelle methode pointe vers quel fichier, ce diagnostic est impossible
#     a distance.
#
# Ce script ecrit donc un rapport complet dans le dossier de sauvegarde, juste
# a cote de errorlog.txt, sous le nom RejuvFR_rapport.txt. Le joueur n'a qu'un
# seul fichier a envoyer pour qu'un crash devienne diagnosticable.
#
# CONTRAINTES DE SECURITE (ce fichier est livre aux joueurs)
#
# 1. Il n'altere JAMAIS le comportement du jeu. L'original logError est appele
#    en premier, avec ses arguments intacts, y compris les mots-cles
#    display: et extramessage:. Le rapport est ecrit dans un ensure.
# 2. Tout est enferme dans des rescue Exception. Une erreur pendant l'ecriture
#    du rapport ne doit jamais provoquer une seconde exception par-dessus
#    celle qu'on est en train de journaliser.
# 3. Le rapport n'appelle aucune methode de traduction du jeu (_INTL et
#    compagnie). En cas de crash du systeme de messages, les appeler
#    relancerait le crash.
# 4. Aucune ecriture n'est supposee reussir : un joueur installe dans
#    C:\Program Files ou dans un dossier synchronise en lecture seule leve
#    EACCES. Chaque ecriture a un repli et ne leve rien.
# 5. Pattern de hook "reinstall" (remove alias, re-alias, redefine) pour
#    survivre au F12, identique a french_translation.rb. Le F12 re-evalue les
#    Scripts, ce qui redefinit logError et effacerait un define_method pose
#    une seule fois.
# =============================================================================

REJUVFR_REPORT_NAME = "RejuvFR_rapport.txt" unless defined?(REJUVFR_REPORT_NAME)
REJUVFR_REPORT_MAX_BYTES = 1_500_000 unless defined?(REJUVFR_REPORT_MAX_BYTES)

# Fichiers officiels du mod. Sert a detecter une installation partielle,
# un fichier tronque, ou un reliquat d'une version precedente.
REJUVFR_OWN_FILES = [
  "patch/messages_fr.dat",
  "patch/Init/french_crashlog.rb",
  "patch/Init/french_translation.rb",
  "patch/Init/french_updater.rb",
  "patch/Mods/french_achievements_retranslate.rb",
  "patch/Mods/french_battle_messages.rb",
  "patch/Mods/french_bosstext.rb",
  "patch/Mods/french_gender.rb",
  "patch/Mods/french_quest_fix.rb",
  "patch/Mods/french_riftdex_retranslate.rb",
  "patch/Mods/french_translation_fallback.rb",
] unless defined?(REJUVFR_OWN_FILES)

# Methodes du jeu que le mod enveloppe. On journalise pour chacune son arite
# et le fichier qui detient la definition courante : c'est exactement ce qui
# permet de voir si la chaine de hooks est intacte ou cassee.
REJUVFR_WATCHED_METHODS = [
  [:Object, :pbLoadLanguage],
  [:Object, :pbSetUpSystem],
  [:Object, :pbChooseLanguage],
  [:Object, :_INTL],
  [:Object, :_MAPINTL],
  [:Object, :pbGetMessageFromHash],
  [:Object, :achievementText],
  [:Object, :bossEntryText],
  [:Messages, :getFromHash],
  [:Messages, :getFromMapHash],
  [:Scene_Map, :update],
] unless defined?(REJUVFR_WATCHED_METHODS)

# ---------------------------------------------------------------------------
# Ecriture du rapport
# ---------------------------------------------------------------------------

def rejuvfr_report_path
  begin
    if defined?(RTP) && RTP.respond_to?(:getSaveFileName)
      p = RTP.getSaveFileName(REJUVFR_REPORT_NAME)
      return p if p && !p.to_s.empty?
    end
  rescue Exception
  end
  "patch/" + REJUVFR_REPORT_NAME
end

def rejuvfr_report_emit(text)
  path = rejuvfr_report_path
  begin
    # Le rapport ne doit pas grossir sans fin sur un crash en boucle.
    if File.exist?(path) && File.size(path) > REJUVFR_REPORT_MAX_BYTES
      begin
        File.open(path, "wb") { |f| f.write("(rapport precedent tronque par RejuvFR)\n") }
      rescue Exception
      end
    end
    File.open(path, "ab") { |f| f.write(text); f.flush }
    return true
  rescue Exception
    # Repli : dossier du mod, puis dossier courant. Si les trois echouent,
    # on abandonne en silence plutot que de lever.
    ["patch/" + REJUVFR_REPORT_NAME, REJUVFR_REPORT_NAME].each do |alt|
      begin
        next if alt == path
        File.open(alt, "ab") { |f| f.write(text); f.flush }
        return true
      rescue Exception
      end
    end
  end
  false
end

def rejuvfr_safe(default = "?")
  yield
rescue Exception
  default
end

# ---------------------------------------------------------------------------
# Collecte : environnement
# ---------------------------------------------------------------------------

def rejuvfr_report_env
  out = []
  out << "  RejuvFR         : " + rejuvfr_safe { defined?(REJUVFR_VERSION) ? REJUVFR_VERSION.to_s : "(french_updater.rb absent)" }
  out << "  Jeu             : " + rejuvfr_safe { (defined?(GAME_TITLE) ? GAME_TITLE.to_s : "?") + " " + (defined?(GAME_VERSION) ? GAME_VERSION.to_s : "?") }
  out << "  Plateforme      : " + rejuvfr_safe { defined?(platform) ? platform.to_s : "?" }
  out << "  Ruby            : " + rejuvfr_safe { RUBY_VERSION.to_s + " " + RUBY_PLATFORM.to_s }
  out << "  Moteur          : " + rejuvfr_safe { defined?(MKXP_Z_VERSION) ? ("mkxp-z " + MKXP_Z_VERSION.to_s) : "?" }
  out << "  Portable        : " + rejuvfr_safe { (defined?(RTP) && RTP.respond_to?(:isPortable)) ? RTP.isPortable.inspect : "?" }
  out << "  Dossier courant : " + rejuvfr_safe { Dir.pwd.to_s }
  out << "  Dossier saves   : " + rejuvfr_safe { (defined?(RTP) && RTP.respond_to?(:getSaveFolder)) ? RTP.getSaveFolder.to_s : "?" }
  out << "  LANGUAGES       : " + rejuvfr_safe { defined?(LANGUAGES) ? LANGUAGES.inspect : "non defini" }
  out << "  Index langue    : " + rejuvfr_safe { (defined?($Settings) && $Settings) ? $Settings.language.inspect : "pas de $Settings" }
  out << "  Genre RejuvFR   : " + rejuvfr_safe { defined?($rejuvfr_gender) ? $rejuvfr_gender.inspect : "non defini" }
  # Etat du catalogue de messages.
  #
  # ATTENTION : ne JAMAIS passer par MessageTypes.getCount / .get ici. Toutes
  # ces methodes appellent delayedLoad, qui declenche le chargement complet de
  # messages_fr.dat (26 Mo de Marshal) si ce n'est pas encore fait. Deux
  # consequences inacceptables pour un outil de diagnostic :
  #   - on modifierait le comportement du jeu en forcant un chargement de
  #     plusieurs secondes a un moment arbitraire, depuis un thread ;
  #   - si c'est justement ce chargement qui plante (fichier tronque, memoire
  #     insuffisante sur JoiPlay 32 bits), le rapport PROVOQUERAIT le crash
  #     qu'il est cense observer.
  # On lit donc les variables d'instance directement : aucun effet de bord.
  #
  # Attention aussi : accolades et non do/end, sinon le bloc se rattacherait a
  # << au lieu de rejuvfr_safe.
  etat = rejuvfr_safe("indetermine") {
    if defined?(MessageTypes)
      parts = []
      [[:@@messages, "actif"], [:@@messagesFallback, "repli"]].each do |cv, label|
        next unless MessageTypes.class_variable_defined?(cv)
        m = MessageTypes.class_variable_get(cv)
        fn = m.instance_variable_get(:@filename)
        msg = m.instance_variable_get(:@messages)
        loc = m.instance_variable_get(:@getTextLocale)
        suffix = loc.nil? ? "" : (" [GetText: " + loc.to_s + "]")
        if !msg.nil? && msg.is_a?(Hash)
          # @messages est un Hash section => Hash de chaines (cf.
          # addMessagesAsHash). Compter les paires de premier niveau ne veut
          # rien dire, on additionne les entrees de chaque section.
          total = 0
          msg.each_value { |v| total += v.length if v.respond_to?(:length) }
          parts << label + "=" + msg.length.to_s + " sections / " + total.to_s + " entrees" + suffix
        elsif !msg.nil?
          parts << label + "=type inattendu (" + msg.class.to_s + ")" + suffix
        elsif !fn.nil?
          parts << label + "=chargement differe, pas encore lu (" + fn.to_s + ")" + suffix
        else
          # Cas critique. loadMessageFile avale TOUTES ses erreurs
          # (rescue -> @messages = nil ; return nil). Un .dat tronque par un
          # antivirus, un unzip incomplet ou un Marshal illisible echoue donc
          # sans lever la moindre exception et sans rien ecrire dans
          # errorlog.txt. C'est invisible autrement, d'ou ce diagnostic
          # explicite.
          parts << label + "=VIDE (echec silencieux de loadMessageFile)" + suffix
        end
      end
      parts.empty? ? "indetermine" : parts.join(" | ")
    else
      "MessageTypes absent"
    end
  }
  out << "  Messages        : " + etat.to_s

  # Verdict explicite : langue francaise active mais catalogue vide = la
  # traduction ne s'applique pas du tout, et le joueur ne voit aucune erreur.
  out << rejuvfr_safe("") {
    verdict = nil
    if defined?(LANGUAGES) && defined?($Settings) && $Settings
      idx = $Settings.language
      nom = (idx.is_a?(Integer) && idx >= 0) ? LANGUAGES.keys[idx] : nil
      fichier = (idx.is_a?(Integer) && idx >= 0) ? LANGUAGES.values[idx] : nil
      if nom.nil?
        verdict = "  ALERTE          : index de langue " + idx.inspect +
                  " hors de LANGUAGES (" + LANGUAGES.length.to_s + " entrees)"
      elsif !fichier.nil? && !File.exist?(fichier)
        verdict = "  ALERTE          : langue " + nom.to_s + " -> fichier absent (" + fichier.to_s + ")"
      end
    end
    verdict.nil? ? "  Coherence langue: ok" : verdict
  }
  out << "  Sauvegarde      : " + rejuvfr_safe { (defined?($Trainer) && $Trainer) ? "chargee" : "aucune" }
  out << "  Carte courante  : " + rejuvfr_safe { (defined?($game_map) && $game_map) ? $game_map.map_id.inspect : "aucune" }
  out
end

# ---------------------------------------------------------------------------
# Collecte : inventaire des fichiers du mod
# ---------------------------------------------------------------------------

def rejuvfr_report_files
  out = []
  REJUVFR_OWN_FILES.each do |f|
    begin
      if File.exist?(f)
        out << sprintf("  %-46s %10d o   %s", f, File.size(f), File.mtime(f).strftime("%Y-%m-%d %H:%M"))
      else
        out << sprintf("  %-46s ABSENT", f)
      end
    rescue Exception
      out << sprintf("  %-46s (illisible)", f)
    end
  end
  # Reliquats et fichiers inattendus dans les dossiers du mod : un script
  # d'une autre version ou d'un autre mod peut hooker les memes methodes.
  begin
    extra = []
    ["patch/Init", "patch/Mods"].each do |d|
      next unless Dir.exist?(d)
      Dir[d + "/*.rb"].each do |f|
        rel = f.sub(/^\.\//, "").tr("\\", "/")
        extra << rel unless REJUVFR_OWN_FILES.include?(rel)
      end
    end
    out << "  Autres scripts presents dans patch/ : " + (extra.empty? ? "aucun" : extra.join(", "))
  rescue Exception
  end
  out
end

# ---------------------------------------------------------------------------
# Collecte : etat de la chaine de hooks
# ---------------------------------------------------------------------------

def rejuvfr_method_origin(mod, meth)
  um = mod.instance_method(meth)
  loc = um.source_location
  where = loc ? (File.basename(loc[0].to_s) + ":" + loc[1].to_s) : "(natif)"
  "arity=" + um.arity.to_s + " -> " + where
rescue Exception => e
  "(introspection impossible: " + e.class.to_s + ")"
end

def rejuvfr_report_hooks
  out = []
  REJUVFR_WATCHED_METHODS.each do |cname, meth|
    begin
      unless Object.const_defined?(cname)
        out << sprintf("  %-34s classe absente", cname.to_s + "#" + meth.to_s)
        next
      end
      mod = Object.const_get(cname)
      unless mod.method_defined?(meth) || mod.private_method_defined?(meth)
        out << sprintf("  %-34s methode absente", cname.to_s + "#" + meth.to_s)
        next
      end
      out << sprintf("  %-34s %s", cname.to_s + "#" + meth.to_s, rejuvfr_method_origin(mod, meth))
    rescue Exception
    end
  end

  # Les alias _orig_ survivent au F12 alors que les define_method sont
  # ecrases. Voir vers quoi chaque alias pointe est LE moyen de detecter un
  # chainage casse ou une recursion (un alias qui pointe vers un fichier du
  # mod alors qu'il devrait pointer vers un Scripts/ du jeu).
  out << ""
  out << "  Alias _orig_ survivants (cible reelle) :"
  [[:Object, Object], [:Messages, nil], [:Scene_Map, nil], [:PokeBattle_Battle, nil]].each do |cname, direct|
    begin
      mod = direct || (Object.const_defined?(cname) ? Object.const_get(cname) : nil)
      next unless mod
      names = (mod.instance_methods(false) + mod.private_instance_methods(false)).grep(/_orig_/).sort
      next if names.empty?
      out << "    [" + cname.to_s + "]"
      names.each do |a|
        out << sprintf("      %-42s %s", a.to_s, rejuvfr_method_origin(mod, a))
      end
    rescue Exception
    end
  end

  begin
    if Object.const_defined?(:LocationWindow)
      anc = LocationWindow.singleton_class.ancestors.first(4).map(&:to_s).join(", ")
      out << "    LocationWindow.singleton ancestors : " + anc
    end
  rescue Exception
  end
  out
end

# ---------------------------------------------------------------------------
# Rapport complet
# ---------------------------------------------------------------------------

def rejuvfr_report_build(header, e = nil, extramessage = nil)
  lines = []
  lines << ""
  lines << "==============================================================="
  lines << header + " - " + rejuvfr_safe { Time.now.to_s }
  lines << "==============================================================="
  if e
    lines << ""
    lines << "EXCEPTION"
    lines << "  Classe  : " + rejuvfr_safe { e.class.to_s }
    lines << "  Message : " + rejuvfr_safe { e.message.to_s[0, 1000] }
    lines << "  Extra   : " + extramessage.to_s if extramessage
    lines << ""
    lines << "BACKTRACE COMPLET (errorlog.txt n'en garde que 25 lignes)"
    bt = rejuvfr_safe([]) { e.backtrace || [] }
    if bt.empty?
      lines << "  (aucun backtrace)"
    else
      # Repliage des repetitions. Sur un SystemStackError le backtrace fait
      # des milliers d'images identiques (10081 lors du test) : ce qui
      # interesse, c'est le CYCLE de methodes, pas sa longueur. On replie
      # chaque suite d'images identiques en une seule ligne comptee.
      compact = []
      bt.each do |l|
        s = l.to_s
        if compact.last && compact.last[0] == s
          compact.last[1] += 1
        else
          compact << [s, 1]
        end
      end
      rendered = compact.map { |txt, n| n > 1 ? (txt + "   (x" + n.to_s + ")") : txt }
      lines << "  (" + bt.length.to_s + " images, " + rendered.length.to_s +
               " apres repliage des repetitions)"
      if rendered.length <= 140
        rendered.each { |l| lines << "  " + l }
      else
        # Seules les deux extremites servent : le sommet dit ou ca a casse,
        # la base dit qui a declenche la recursion.
        rendered.first(90).each { |l| lines << "  " + l }
        lines << "  ... (" + (rendered.length - 130).to_s + " images omises au milieu) ..."
        rendered.last(40).each { |l| lines << "  " + l }
      end
    end
  end
  lines << ""
  lines << "ENVIRONNEMENT"
  lines.concat(rejuvfr_report_env)
  lines << ""
  lines << "FICHIERS DU MOD"
  lines.concat(rejuvfr_report_files)
  lines << ""
  lines << "CHAINE DE HOOKS"
  lines.concat(rejuvfr_report_hooks)
  lines << ""
  lines.join("\n") + "\n"
rescue Exception => err
  # Meme la construction du rapport est faillible : on rend au moins ca.
  "\n=== RejuvFR : rapport incomplet (" + err.class.to_s + ") ===\n"
end

def rejuvfr_report_exception(e, extramessage = nil)
  rejuvfr_report_emit(rejuvfr_report_build("RAPPORT D'ERREUR RejuvFR", e, extramessage))
end

# ---------------------------------------------------------------------------
# Installation du hook sur logError
#
# Signature reelle du jeu (Scripts/ScriptLoader.rb) :
#   def logError(e, display: false, extramessage: nil)
# On la reproduit a l'identique et on transmet les mots-cles tels quels.
# ---------------------------------------------------------------------------

def rejuvfr_install_crashlog
  return false unless Object.method_defined?(:logError) || Object.private_method_defined?(:logError)
  s = $VERBOSE
  $VERBOSE = nil
  begin
    Object.class_eval do
      if method_defined?(:_orig_logError_rejuvfr) || private_method_defined?(:_orig_logError_rejuvfr)
        remove_method(:_orig_logError_rejuvfr) rescue nil
      end
      alias_method :_orig_logError_rejuvfr, :logError
      define_method(:logError) do |err, display: false, extramessage: nil|
        begin
          _orig_logError_rejuvfr(err, display: display, extramessage: extramessage)
        ensure
          begin
            rejuvfr_report_exception(err, extramessage)
          rescue Exception
            # On ne relance jamais par-dessus l'erreur d'origine.
          end
        end
      end
      # logError est defini par un "def" de haut niveau dans
      # Scripts/ScriptLoader.rb, donc prive sur Object. define_method le
      # rendrait public : on restaure la visibilite d'origine pour ne rien
      # changer a la surface publique du jeu.
      private :logError
      private :_orig_logError_rejuvfr
    end
    true
  rescue Exception
    false
  ensure
    $VERBOSE = s
  end
end

rejuvfr_installed_crashlog = rejuvfr_install_crashlog

# Instantane de demarrage. Ecrit une seule fois par lancement : meme sans
# crash, il donne l'etat exact de l'installation du joueur. C'est ce qui
# manquait le plus pour diagnostiquer un rapport "ca marche pas".
begin
  unless $rejuvfr_boot_reported
    $rejuvfr_boot_reported = true
    # Les hooks poses par thread (french_translation.rb) mettent un instant a
    # s'installer. On laisse passer le demarrage avant l'instantane pour que
    # la chaine de hooks journalisee soit la chaine definitive.
    Thread.new do
      begin
        sleep 15
        rejuvfr_report_emit(rejuvfr_report_build("DEMARRAGE RejuvFR (instantane, pas une erreur)"))
      rescue Exception
      end
    end
  end
rescue Exception
end

# Trace minimale si le hook n'a pas pu etre pose : sans ca, l'echec serait
# totalement silencieux et le joueur n'aurait aucun rapport du tout.
begin
  unless rejuvfr_installed_crashlog
    rejuvfr_report_emit("\n=== RejuvFR : hook logError NON installe (" +
                        rejuvfr_safe { Time.now.to_s } + ") ===\n")
  end
rescue Exception
end
