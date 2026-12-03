# Verificateur + telechargeur de mise a jour pour RejuvFR.
#
# Au chargement d'une partie, on interroge l'API GitHub Releases. Si une
# version plus recente est disponible, on propose au joueur de la telecharger,
# on extrait dans un dossier temporaire .rejuvfr_update/, on spawn un script
# detache qui va deplacer les fichiers apres l'arret du jeu, puis on
# quitte proprement.
#
# Architecture cross-platform :
#   Windows : .bat + wrapper .vbs (WScript.Shell.Run cache), robocopy.
#   Linux / macOS : .sh + cp -Rf + nohup detache.
# Le staging dans un dossier temporaire evite les locks fichiers qui
# empechent d'ecraser messages_fr.dat pendant l'execution.

REJUVFR_VERSION = "1.1.40"
REJUVFR_REPO = "EtagereKallax/RejuvFR" # fork de bss3m/RejuvFR : les mises a jour viennent du fork
REJUVFR_API = "https://api.github.com/repos/#{REJUVFR_REPO}/releases/latest"
REJUVFR_URL = "https://github.com/#{REJUVFR_REPO}/releases/latest"
REJUVFR_CACHE_PATH = "patch/.rejuvfr_update_check"
REJUVFR_LOG_PATH = "patch/.rejuvfr_updater.log"
REJUVFR_ZIP_TMP = "patch/.rejuvfr_download.zip"
REJUVFR_STAGING_DIR = ".rejuvfr_update"
REJUVFR_APPLY_BAT = ".rejuvfr_apply.bat"
REJUVFR_APPLY_VBS = ".rejuvfr_apply.vbs"
REJUVFR_APPLY_SH  = ".rejuvfr_apply.sh"

# Detection plateforme. mkxp-z tourne sur Windows / Linux / macOS.
# Sur Linux/macOS on utilise un .sh + cp -rf + fork detache. Sur Windows
# on garde le .bat + wrapper .vbs pour cacher la console.
REJUVFR_IS_WINDOWS = (RUBY_PLATFORM =~ /mswin|mingw|cygwin/) ? true : false
REJUVFR_IS_MACOS   = (RUBY_PLATFORM =~ /darwin/) ? true : false
REJUVFR_IS_LINUX   = (RUBY_PLATFORM =~ /linux/) ? true : false

$rejuvfr_update_info = nil

def rejuvfr_log(msg)
  File.open(REJUVFR_LOG_PATH, "a") { |f| f.puts "[RejuvFR #{Time.now}] #{msg}" }
rescue
end

def rejuvfr_already_notified?(latest)
  return false unless File.exist?(REJUVFR_CACHE_PATH)
  File.read(REJUVFR_CACHE_PATH).strip == latest
rescue
  false
end

def rejuvfr_mark_notified(latest)
  File.write(REJUVFR_CACHE_PATH, latest)
rescue
end

def rejuvfr_version_gt?(a, b)
  aa = a.gsub(/^v/, '').split('.').map(&:to_i)
  bb = b.gsub(/^v/, '').split('.').map(&:to_i)
  (aa <=> bb) > 0
rescue
  false
end

# --- Detection ---
#
# Auto-updater desactive sur JoiPlay / Kirin (mobile) : ces environnements
# n'ont pas net/http ni cmd.exe/robocopy pour appliquer le patch. Les
# utilisateurs mobiles doivent telecharger la mise a jour manuellement
# depuis GitHub Releases. Le hook Scene_Map plus bas reste actif mais ne
# fera rien tant que $rejuvfr_update_info reste nil (cas mobile).

REJUVFR_ON_MOBILE = (defined?($joiplay) && $joiplay) || (defined?($kirin) && $kirin)
if REJUVFR_ON_MOBILE
  rejuvfr_log("Auto-updater desactive (JoiPlay/Kirin)")
else

Thread.new do
  begin
    require 'net/http'
    require 'uri'
    require 'json'
    uri = URI.parse(REJUVFR_API)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 4
    http.read_timeout = 4
    req = Net::HTTP::Get.new(uri.request_uri)
    req["User-Agent"] = "RejuvFR/#{REJUVFR_VERSION}"
    res = http.request(req)
    if res.is_a?(Net::HTTPSuccess)
      data = JSON.parse(res.body)
      latest = (data["tag_name"] || "").gsub(/^v/, '')
      unless latest.empty?
        if rejuvfr_version_gt?(latest, REJUVFR_VERSION) && !rejuvfr_already_notified?(latest)
          zip_asset = (data["assets"] || []).find { |a| a["name"].to_s =~ /\.zip$/i }
          $rejuvfr_update_info = {
            version: latest,
            zip_url: zip_asset ? zip_asset["browser_download_url"] : nil,
          }
          rejuvfr_log("Detected update v#{latest}")
        end
      end
    end
  rescue => e
    rejuvfr_log("Detection failed: #{e.class}: #{e.message}")
  end
end

end  # fin du if !REJUVFR_ON_MOBILE (thread detection desactive sur mobile)

# --- Telechargement (redirections par recursion) ---

def rejuvfr_fetch(url, dest_path, redirects_left = 5)
  require 'net/http'
  require 'uri'
  uri = URI.parse(url)
  return false unless uri.host
  result = false
  Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https') do |http|
    http.open_timeout = 10
    http.read_timeout = 180
    req = Net::HTTP::Get.new(uri.request_uri)
    req["User-Agent"] = "RejuvFR/#{REJUVFR_VERSION}"
    res = http.request(req)
    case res
    when Net::HTTPRedirection
      if redirects_left > 0
        loc = res['location']
        unless loc.nil? || loc.empty?
          new_url = loc.start_with?('http') ? loc : URI.join(url, loc).to_s
          # On sort du bloc puis on rappelle recursivement (evite les ennuis
          # de reutilisation de la session Net::HTTP inter-hosts).
          result = :redirect
          $rejuvfr_next_url = new_url
        end
      else
        rejuvfr_log("Too many redirects on #{url}")
      end
    when Net::HTTPSuccess
      File.open(dest_path, 'wb') { |f| f.write(res.body) }
      result = true
    else
      rejuvfr_log("HTTP #{res.code} on #{url}")
    end
  end
  if result == :redirect
    next_url = $rejuvfr_next_url
    $rejuvfr_next_url = nil
    return rejuvfr_fetch(next_url, dest_path, redirects_left - 1)
  end
  result == true
rescue => e
  rejuvfr_log("Fetch failed: #{e.class}: #{e.message}")
  false
end

# --- Extraction dans un dossier de staging ---
#
# Robustesse :
# - Rescue LoadError separement (require 'zip' est un ScriptError, pas
#   catche par rescue StandardError) : evite un crash si rubyzip absent.
# - Compte les entrees effectivement extraites et refuse false si zero
#   (protection contre packaging release avec wrapper folder GitHub-style
#   RejuvFR-<sha>/patch/... qui matcherait rien et laisserait un staging
#   vide sans erreur).
# - Detecte + strip un prefixe wrapper commun (ex: 'RejuvFR-main/')
#   pour tolerer les zips archive GitHub.
# - Path validation : refuse toute entree resolue hors du staging_dir
#   (defense en profondeur contre zip slip).

def rejuvfr_extract_to_staging(zip_path, staging_dir)
  begin
    require 'zip'
    require 'fileutils'
  rescue LoadError => e
    rejuvfr_log("rubyzip unavailable: #{e.class}: #{e.message}")
    return false
  end

  # Preflight : verifier que le zip existe, n'est pas vide, et a la signature
  # ZIP standard 'PK\x03\x04' (indique un fichier non-tronque). Sinon on
  # abort tot avec un diag clair (le cas 'network hiccup' donne un fichier
  # partial dont Zip::File.open leve une erreur peu claire).
  unless File.exist?(zip_path)
    rejuvfr_log("Zip file missing: #{zip_path}")
    return false
  end
  zsize = File.size(zip_path) rescue 0
  if zsize < 100
    rejuvfr_log("Zip file too small (#{zsize} bytes) : partial download?")
    return false
  end
  begin
    sig = File.open(zip_path, 'rb') { |f| f.read(4) }
    unless sig == "PK\x03\x04".b || sig == "PK\x05\x06".b || sig == "PK\x07\x08".b
      rejuvfr_log("Zip magic bytes wrong (got #{sig.bytes.map { |b| b.to_s(16) }.join(' ')}) : truncated/HTML page?")
      return false
    end
  rescue => e
    rejuvfr_log("Zip preflight read failed: #{e.class}: #{e.message}")
    return false
  end
  rejuvfr_log("Zip preflight OK, size=#{zsize}")

  # Nettoyage du staging precedent : critique si tentative anterieure a
  # laisse des fichiers verrouilles par l'AV.
  if File.exist?(staging_dir)
    begin
      FileUtils.rm_rf(staging_dir)
    rescue => e
      rejuvfr_log("Cannot clean previous staging dir (locked?): #{e.class}: #{e.message}")
      return false
    end
  end
  begin
    FileUtils.mkdir_p(staging_dir)
  rescue => e
    rejuvfr_log("Cannot create staging dir (permission?): #{e.class}: #{e.message}")
    return false
  end
  staging_root = File.expand_path(staging_dir)
  extracted = 0
  skipped = 0
  errors = 0
  wrapper_prefix = nil

  begin
    Zip::File.open(zip_path) do |zf|
      total = zf.entries.length
      rejuvfr_log("Zip opened, #{total} entries")

      # Detection wrapper (RejuvFR-<sha>/patch/... au lieu de patch/...)
      names = zf.entries.map { |e| e.name.to_s }
                       .reject { |n| n.empty? || n.start_with?('__MACOSX', '.git') }
      if names.any? && names.none? { |n| n.start_with?('patch/', 'patch\\') }
        first_seg = names.first.tr('\\', '/').split('/', 2).first
        if first_seg && !first_seg.empty? &&
           names.all? { |n| n.tr('\\', '/').start_with?(first_seg + '/') }
          wrapper_prefix = first_seg + '/'
          rejuvfr_log("Detected wrapper prefix: #{wrapper_prefix}")
        end
      end

      zf.each do |entry|
        name = entry.name.to_s.tr('\\', '/')
        if name.empty? || name.start_with?('__MACOSX', '.git')
          skipped += 1
          next
        end
        if wrapper_prefix && name.start_with?(wrapper_prefix)
          name = name[wrapper_prefix.length..]
        end
        unless name.start_with?('patch/')
          skipped += 1
          next
        end
        target = File.expand_path(File.join(staging_dir, name))
        unless target == staging_root ||
               target.start_with?(staging_root + File::SEPARATOR)
          rejuvfr_log("Refused entry outside staging: #{entry.name}")
          skipped += 1
          next
        end

        # Windows MAX_PATH check (260 chars) : si le chemin final est trop
        # long, l'extraction va rater avec un message obscur. Anticipation.
        if target.length > 250 && REJUVFR_IS_WINDOWS
          rejuvfr_log("Path too long (#{target.length} chars): #{target}")
          errors += 1
          next
        end

        if entry.directory?
          begin
            FileUtils.mkdir_p(target)
          rescue => e
            rejuvfr_log("mkdir_p failed on #{name}: #{e.class}: #{e.message}")
            errors += 1
          end
          next
        end

        dir = File.dirname(target)
        if dir && dir != '.'
          begin
            FileUtils.mkdir_p(dir)
          rescue => e
            rejuvfr_log("Parent mkdir_p failed for #{name}: #{e.class}: #{e.message}")
            errors += 1
            next
          end
        end

        # Extraction : compat rubyzip 1.x / 2.x / 3.x
        # rubyzip 1.x : extract(entry, dest) { true } - block for overwrite
        # rubyzip 2.x+ : extract(dest_path) sur l'entry, ou continue_on_exists_proc
        # Fallback : manual write via entry.get_input_stream
        extract_ok = false
        begin
          if entry.respond_to?(:extract)
            # rubyzip 2.x/3.x : entry.extract(destination_path)
            # supprime la cible d'abord pour eviter l'exception
            File.unlink(target) if File.exist?(target)
            entry.extract(target)
            extract_ok = true
          else
            # Fallback ancien : Zip::File#extract
            File.unlink(target) if File.exist?(target)
            zf.extract(entry, target)
            extract_ok = true
          end
        rescue => e
          # Fallback manuel : lire input stream + ecrire binaire.
          # Contourne les bugs API et signature-block differents.
          rejuvfr_log("Std extract failed on #{name}: #{e.class}: #{e.message}, trying stream fallback")
          begin
            content = entry.get_input_stream.read
            File.open(target, 'wb') { |f| f.write(content) }
            extract_ok = true
          rescue => e2
            rejuvfr_log("Stream fallback also failed on #{name}: #{e2.class}: #{e2.message}")
            errors += 1
          end
        end
        extracted += 1 if extract_ok
      end

      rejuvfr_log("Extraction summary: #{extracted} extracted, #{skipped} skipped, #{errors} errors, #{total} total")
    end
  rescue => e
    rejuvfr_log("Zip open/extract failed: #{e.class}: #{e.message}")
    return false
  end

  if extracted == 0
    rejuvfr_log("Zip extraction produced 0 files (packaging error, wrong wrapper, or all entries filtered)")
    return false
  end

  # Verification post-extraction : au moins messages_fr.dat doit exister
  # (ou un fichier .rb dans patch/Init ou patch/Mods)
  key_files = [
    File.join(staging_dir, 'patch', 'messages_fr.dat'),
    File.join(staging_dir, 'patch', 'Init', 'french_updater.rb'),
    File.join(staging_dir, 'patch', 'Init', 'french_translation.rb'),
  ]
  if key_files.none? { |f| File.exist?(f) }
    rejuvfr_log("Post-extract sanity check FAILED: none of the key files present in staging")
    return false
  end

  true
end

# --- Script batch detache ---
# Ce script attend que le jeu se ferme, deplace les fichiers du staging vers
# patch/, puis se supprime. Sur Windows uniquement.

# CORRECTIF v1.1.40 - chemins d'installation accentues.
#
# Jusqu'en v1.1.39 ce generateur incrustait des chemins ABSOLUS dans le corps
# du .bat (cd /d "C:\Users\...", robocopy "...", start "...\Rejuvenation.exe").
# Le fichier etait ecrit par File.write, donc en UTF-8, alors que cmd.exe
# decode un .bat avec la page de code OEM (850/437) et wscript.exe un .vbs en
# ANSI (CP1252 sur Windows FR). Sur un chemin contenant un accent les octets ne
# se relisaient pas : "Telechargement" devenait "TA(c)lA(c)chargement", le bat
# etait introuvable, l'installation echouait avec l'erreur 0x80070002 et le
# jeu, deja ferme par exit!, ne se relancait jamais.
#
# Ce bug a deja ete signale par un joueur et corrige par le commit 4766e10
# ("fix updater sur chemins accentues"), mais ce commit a ete annule en bloc
# par ecdf429 a cause d'un crash au boot provenant de son AUTRE moitie
# (installation synchrone des hooks). Le correctif d'encodage a disparu avec,
# et n'avait jamais ete restaure : v1.1.39 reecrivait encore en UTF-8.
#
# Correctif definitif, sans rien reintroduire de la partie risquee : le .bat ne
# contient plus AUCUN chemin absolu. Il se localise lui-meme via %~dp0 et
# n'utilise que des chemins relatifs. Comme les constantes REJUVFR_* sont
# toutes en ASCII pur, le corps du fichier est garanti 100 % ASCII quel que
# soit le dossier d'installation : plus aucune page de code ne peut le casser.
def rejuvfr_write_apply_bat(staging_dir, bat_path)
  # Chemins RELATIFS uniquement. %~dp0 = dossier du .bat, c'est-a-dire la
  # racine du jeu (bat_path = REJUVFR_APPLY_BAT, ecrit a la racine).
  staging_rel = staging_dir.tr("/", "\\")
  zip_rel = REJUVFR_ZIP_TMP.tr("/", "\\")

  content = <<~BAT
    @echo off
    setlocal

    rem Se placer dans le dossier du script lui-meme. Aucun chemin absolu
    rem n'est incruste ici : c'est ce qui rend le bat insensible aux accents
    rem et a la page de code de cmd.exe.
    cd /d "%~dp0"

    rem Attendre que le jeu se ferme pour liberer les locks sur patch/
    timeout /t 3 /nobreak >nul 2>&1

    if not exist "#{staging_rel}\\patch" goto :end

    rem Copier les fichiers du staging vers patch/.
    rem /IS /IT : robocopy ne copie PAS par defaut un fichier qu'il juge
    rem identique (meme taille et meme horodatage). Pour un installeur
    rem c'est le mauvais defaut : la version du staging doit toujours
    rem gagner. Un fichier saute laisse le mod dans un etat mixte,
    rem impossible a diagnostiquer. /IS /IT rend la copie inconditionnelle.
    robocopy "#{staging_rel}\\patch" "patch" /E /IS /IT /R:5 /W:2 /NFL /NDL /NJH /NJS >nul 2>&1

    rem Nettoyer le dossier de staging
    rmdir /S /Q "#{staging_rel}" 2>nul

    rem Supprimer le zip temporaire
    if exist "#{zip_rel}" del /Q "#{zip_rel}" 2>nul

    :end
    rem Relancer Rejuvenation
    if exist "Rejuvenation.exe" (
      start "" "Rejuvenation.exe"
    )
    rem Supprimer le vbs wrapper puis se supprimer soi-meme
    if exist "#{REJUVFR_APPLY_VBS}" del /Q "#{REJUVFR_APPLY_VBS}" 2>nul
    del "%~f0"
  BAT
  # binwrite + CRLF explicite : on ecrit les octets tels quels sans laisser la
  # couche texte de Ruby choisir une conversion.
  File.binwrite(bat_path, content.gsub(/\r?\n/, "\r\n"))
  # Garde-fou : un fichier vide ou absent ferait exit! dans le vide.
  File.exist?(bat_path) && File.size(bat_path) > 0
rescue => e
  rejuvfr_log("Write bat failed: #{e.class}: #{e.message}")
  false
end

# --- Wrapper VBScript pour lancer le .bat en mode masqu\xC3\xA9 (pas de fenetre CMD) ---
# On genere un .vbs de 3 lignes qui invoque le .bat via WScript.Shell.Run
# avec le flag intWindowStyle = 0 (fenetre invisible). Le .bat lui-meme fait
# tout le travail (attente 3s, robocopy, cleanup) sans jamais afficher de
# console. Compatible Windows XP a Windows 11.

def rejuvfr_write_apply_vbs(bat_path, vbs_path)
  # Meme principe que pour le .bat : aucun chemin absolu incruste. Le VBS
  # retrouve son propre dossier a l'execution via WScript.ScriptFullName, que
  # WSH fournit deja correctement encode. Le corps du fichier reste donc ASCII
  # pur meme si le jeu est installe dans un dossier accentue.
  #
  # Chr(34) plutot que des guillemets echappes : le quadruple guillemet de
  # VBScript etait illisible et c'est la qu'on perdait la citation du chemin.
  bat_name = File.basename(bat_path)
  content = <<~VBS
    Set objFSO = CreateObject("Scripting.FileSystemObject")
    Set objShell = CreateObject("WScript.Shell")
    strDir = objFSO.GetParentFolderName(WScript.ScriptFullName)
    objShell.CurrentDirectory = strDir
    strBat = objFSO.BuildPath(strDir, "#{bat_name}")
    objShell.Run Chr(34) & strBat & Chr(34), 0, False
    Set objShell = Nothing
    Set objFSO = Nothing
  VBS
  # UTF-16 LE avec BOM : format Unicode natif de Windows Script Host. Avec le
  # BOM, WSH ne devine plus la page de code, il lit de l'Unicode. C'est la
  # partie du commit 4766e10 qui avait ete perdue dans le revert.
  File.binwrite(vbs_path, "\xFF\xFE".b + content.encode("UTF-16LE").b)
  File.exist?(vbs_path) && File.size(vbs_path) > 0
rescue => e
  rejuvfr_log("Write vbs failed: #{e.class}: #{e.message}")
  false
end

# --- Script shell pour Linux / macOS ---
# Ecrit un .sh qui attend la fermeture du jeu (sleep 3), copie le staging
# dans patch/, nettoie, puis se supprime. binwrite pour ecrire en LF pur
# meme si on genere le fichier depuis Windows (utile pour tests).

def rejuvfr_write_apply_sh(staging_dir, sh_path)
  game_dir    = File.expand_path(".")
  staging_abs = File.expand_path(staging_dir)
  zip_abs     = File.expand_path(REJUVFR_ZIP_TMP)
  patch_abs   = File.expand_path("patch")
  # Nom du binaire de relance : Rejuvenation.exe sur mkxp-z Windows,
  # mkxp-z (ou "Rejuvenation") sur Linux, mkxp-z.app/Contents/MacOS/mkxp-z
  # sur macOS. On tente plusieurs candidats.
  relaunch_cmd = if REJUVFR_IS_MACOS
    %Q{if [ -d "#{game_dir}/mkxp-z.app" ]; then open "#{game_dir}/mkxp-z.app"; elif [ -x "#{game_dir}/mkxp-z" ]; then "#{game_dir}/mkxp-z" & fi}
  else
    # Linux : mkxp-z ou Rejuvenation (selon le packaging)
    %Q{if [ -x "#{game_dir}/mkxp-z" ]; then "#{game_dir}/mkxp-z" & elif [ -x "#{game_dir}/Rejuvenation" ]; then "#{game_dir}/Rejuvenation" & fi}
  end
  content = <<~SH
    #!/bin/sh
    # Auto-generated by RejuvFR updater. Applies staged patch and relaunches.
    cd "#{game_dir}" || exit 1
    sleep 3
    if [ -d "#{staging_abs}/patch" ]; then
      cp -Rf "#{staging_abs}/patch/." "#{patch_abs}/" 2>/dev/null
    fi
    rm -rf "#{staging_abs}" 2>/dev/null
    [ -f "#{zip_abs}" ] && rm -f "#{zip_abs}" 2>/dev/null
    #{relaunch_cmd}
    rm -f "$0"
  SH
  # binwrite en LF pur (empeche CRLF si le fichier est genere depuis
  # Windows par erreur). chmod +x pour rendre executable.
  File.binwrite(sh_path, content.gsub(/\r\n?/, "\n"))
  begin
    File.chmod(0o755, sh_path)
  rescue
    # File.chmod peut echouer sur certains FS (NTFS via mkxp-z), on ignore :
    # on lancera de toute facon via "sh script.sh" (pas via ./script.sh).
  end
  true
rescue => e
  rejuvfr_log("Write sh failed: #{e.class}: #{e.message}")
  false
end

# --- Message helper (fallback si Kernel.pbMessage indisponible) ---

def rejuvfr_safe_message(text, commands = nil, default = 0)
  if commands
    return Kernel.pbMessage(text, commands, default) if Kernel.respond_to?(:pbMessage)
    return pbMessage(text, commands, default) if defined?(pbMessage)
    puts "[RejuvFR] #{text}"
    return default
  else
    return Kernel.pbMessage(text) if Kernel.respond_to?(:pbMessage)
    return pbMessage(text) if defined?(pbMessage)
    puts "[RejuvFR] #{text}"
    return nil
  end
end

def rejuvfr_prompt_and_apply(info)
  latest = info[:version]
  msg = "Nouvelle version de RejuvFR disponible : v#{latest}\n(actuelle : v#{REJUVFR_VERSION})\n\nTélécharger et installer maintenant ?"
  choice = rejuvfr_safe_message(msg, ["Oui", "Non"], 1)
  if choice != 0
    rejuvfr_mark_notified(latest)
    return
  end
  unless info[:zip_url]
    rejuvfr_safe_message("Aucun fichier ZIP disponible.\nRendez-vous sur :\n#{REJUVFR_URL}")
    rejuvfr_mark_notified(latest)
    return
  end
  # Telechargement + extraction en tache de fond avec pump de la loop
  # graphics/input, sinon le main thread bloque jusqu'a 190s (10s connect
  # + 180s read timeout) et Windows marque la fenetre 'Not responding'
  # apres ~5s. Le pump laisse la scene tourner et evite le force-kill
  # utilisateur.
  rejuvfr_safe_message("Téléchargement de la mise à jour...\\wtnp[45]")
  download_ok = nil
  t = Thread.new do
    begin
      download_ok = rejuvfr_fetch(info[:zip_url], REJUVFR_ZIP_TMP)
    rescue => e
      rejuvfr_log("Fetch thread crashed: #{e.class}: #{e.message}")
      download_ok = false
    end
  end
  while t.alive?
    begin
      Graphics.update
    rescue
    end
    begin
      Input.update
    rescue
    end
    sleep 0.016
  end
  t.join rescue nil
  unless download_ok
    rejuvfr_safe_message("Le téléchargement a échoué.\nRendez-vous sur :\n#{REJUVFR_URL}")
    return
  end
  extract_ok = nil
  t = Thread.new do
    begin
      extract_ok = rejuvfr_extract_to_staging(REJUVFR_ZIP_TMP, REJUVFR_STAGING_DIR)
    rescue => e
      rejuvfr_log("Extract thread crashed: #{e.class}: #{e.message}")
      extract_ok = false
    end
  end
  while t.alive?
    begin
      Graphics.update
    rescue
    end
    begin
      Input.update
    rescue
    end
    sleep 0.016
  end
  t.join rescue nil
  unless extract_ok
    log_hint = REJUVFR_LOG_PATH.gsub('/', '\\')
    rejuvfr_safe_message("L'extraction a échoué.\n\nVous pouvez :\n- Télécharger manuellement :\n#{REJUVFR_URL}\n- Ou envoyer #{log_hint}\npour aider au diagnostic.")
    return
  end
  # Dispatch selon la plateforme : Windows -> .bat + wrapper .vbs cache,
  # Linux/macOS -> .sh detache via fork/spawn.
  if REJUVFR_IS_WINDOWS
    unless rejuvfr_write_apply_bat(REJUVFR_STAGING_DIR, REJUVFR_APPLY_BAT)
      rejuvfr_safe_message("Impossible de préparer l'installation.\nRendez-vous sur :\n#{REJUVFR_URL}")
      return
    end
    unless rejuvfr_write_apply_vbs(REJUVFR_APPLY_BAT, REJUVFR_APPLY_VBS)
      rejuvfr_safe_message("Impossible de préparer l'installation.\nRendez-vous sur :\n#{REJUVFR_URL}")
      return
    end
  else
    # Linux / macOS
    unless rejuvfr_write_apply_sh(REJUVFR_STAGING_DIR, REJUVFR_APPLY_SH)
      rejuvfr_safe_message("Impossible de préparer l'installation.\nRendez-vous sur :\n#{REJUVFR_URL}")
      return
    end
  end
  # Spawn detache du script d'application. Sur Windows on lance le wrapper
  # VBScript (aucune fenetre CMD visible). Sur Linux/macOS on lance le .sh
  # directement via "sh script.sh" (evite les problemes de chmod sur NTFS).
  begin
    if REJUVFR_IS_WINDOWS
      vbs_abs = File.expand_path(REJUVFR_APPLY_VBS)
      if defined?(spawn) && Process.respond_to?(:detach)
        pid = spawn("wscript.exe", vbs_abs, [:out, :err] => [REJUVFR_LOG_PATH, "a"])
        Process.detach(pid)
      else
        # Fallback : system + start (bloque brievement mais fonctionne)
        system("wscript.exe \"#{vbs_abs}\"")
      end
    else
      sh_abs = File.expand_path(REJUVFR_APPLY_SH)
      if defined?(spawn) && Process.respond_to?(:detach)
        # nohup pour survivre a la fermeture du process pere ; sh au lieu
        # de bash (POSIX-only, dispo partout).
        pid = spawn("nohup", "sh", sh_abs, [:out, :err] => [REJUVFR_LOG_PATH, "a"], :pgroup => true)
        Process.detach(pid)
      else
        # Fallback : system + & (detachement shell)
        system("nohup sh \"#{sh_abs}\" >/dev/null 2>&1 &")
      end
    end
    # IMPORTANT : on ne mark_notified PAS ici.
    # Si le .bat/.sh echoue silencieusement (WSH desactive par GPO,
    # AV quarantine, robocopy timeout, install sous Program Files sans
    # elevation), le jeu relance sur la vieille version. Sans mark, le
    # prompt refire automatiquement au prochain boot (car
    # rejuvfr_version_gt?(latest, REJUVFR_VERSION) est toujours vrai).
    # Sur apply reussi, REJUVFR_VERSION passe a latest et
    # rejuvfr_version_gt? devient false -> pas de prompt (correct).
    rejuvfr_safe_message("Mise à jour prête !\nLe jeu va se fermer.\nIl se relancera automatiquement dans quelques secondes.")
    begin
      exit!
    rescue
      exit
    end
  rescue => e
    rejuvfr_log("Spawn failed: #{e.class}: #{e.message}")
    rejuvfr_safe_message("Impossible de lancer l'installation.\nRendez-vous sur :\n#{REJUVFR_URL}")
  end
rescue => e
  rejuvfr_log("Prompt failed: #{e.class}: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}")
end

# --- Hook : proposer la mise a jour au chargement d'une partie ---
#
# On hooke Scene_Map#update (pas #main). En hookant #main, on affichait le
# prompt AVANT createSpritesets/Graphics.transition/Input.update -> l'input
# n'etait pas actif et le message etait non-quittable.
#
# On attend en plus quelques frames pour que la scene soit stabilisee et
# que l'utilisateur voie bien qu'il est en jeu.

$rejuvfr_frames_before_prompt = 60  # ~1 seconde a 60 fps

Thread.new do
  # Attendre que Scene_Map SOIT defini ET que sa methode #update existe.
  # Scene_Map est reouvert plusieurs fois par les scripts Rejuv qui ajoutent
  # #update tard : polling sur defined?(Scene_Map) seul cause un NameError
  # (undefined method 'update' for class 'Scene_Map') lors de l'alias_method.
  600.times do
    break if defined?(Scene_Map) && Scene_Map.method_defined?(:update)
    sleep 0.05
  end
  next unless defined?(Scene_Map) && Scene_Map.method_defined?(:update)
  s = $VERBOSE
  $VERBOSE = nil
  # NOTE v1.1.37 : REVERT vers alias_method. Le mix prepend+alias_method
  # entre les 2 hooks Scene_Map#update (updater + gender) creait recursion.
  begin
    Scene_Map.class_eval do
      # CORRECTIF v1.1.40 - recursion infinie apres un F12 (SystemStackError).
      #
      # Deux fichiers du mod enveloppent Scene_Map#update : french_updater.rb
      # (dans patch/Init) et french_gender.rb (dans patch/Mods). L'ordre de
      # chargement est INIT -> patch/Init -> SCRIPTS -> patch/Mods. Au F12 tout
      # est re-evalue dans la MEME VM Ruby : les alias_method survivent, les
      # define_method sont ecrases.
      #
      # Consequence : quand patch/Init est re-evalue, Scene_Map#update est
      # encore le wrapper de la session precedente (Scripts n'a pas encore ete
      # re-evalue). L'alias capturait donc un wrapper du mod au lieu de la
      # vraie methode, et la chaine se refermait sur elle-meme :
      #
      #   update -> wrapper_updater_2 -> _orig_updater (= wrapper_gender_1)
      #          -> _orig_gender (= wrapper_updater_1) -> _orig_updater
      #          -> wrapper_gender_1 -> ... a l'infini
      #
      # d'ou "SystemStackError: stack level too deep". C'est exactement la
      # signature des 10 entrees d'errorlog.txt de la 14.0.17, et ca depend de
      # l'ordonnancement des threads, ce qui explique le caractere intermittent.
      #
      # Garde-fou : on refuse de capturer une methode qui vient deja d'un
      # fichier du mod. Dans ce cas l'alias existant pointe deja vers la vraie
      # methode sous notre wrapper, donc on le conserve tel quel et on se
      # contente de redefinir update. La chaine ne peut plus se refermer, quel
      # que soit l'ordre d'execution des threads.
      _rejuvfr_a = method_defined?(:_orig_update_rejuvfr_updater) ||
                   private_method_defined?(:_orig_update_rejuvfr_updater)
      _rejuvfr_loc = (instance_method(:update).source_location rescue nil)
      _rejuvfr_mine = !_rejuvfr_loc.nil? &&
                      !(_rejuvfr_loc[0].to_s =~ /french_|rejuvfr/i).nil?
      unless _rejuvfr_a && _rejuvfr_mine
        remove_method(:_orig_update_rejuvfr_updater) rescue nil if _rejuvfr_a
        alias_method :_orig_update_rejuvfr_updater, :update
      end
      define_method(:update) do
        _orig_update_rejuvfr_updater
        begin
          if $rejuvfr_update_info && defined?($Trainer) && $Trainer && !@_rejuvfr_notified
            busy = false
            begin
              busy ||= $game_temp && $game_temp.message_window_showing
              busy ||= $game_temp && $game_temp.player_transferring
              busy ||= $game_temp && $game_temp.transition_processing
              busy ||= $game_system && $game_system.map_interpreter && $game_system.map_interpreter.running?
            rescue
            end
            unless busy
              @_rejuvfr_wait_frames ||= $rejuvfr_frames_before_prompt
              if @_rejuvfr_wait_frames > 0
                @_rejuvfr_wait_frames -= 1
              else
                @_rejuvfr_notified = true
                info = $rejuvfr_update_info
                $rejuvfr_update_info = nil
                rejuvfr_prompt_and_apply(info)
              end
            end
          end
        rescue => e
          rejuvfr_log("Scene_Map update hook failed: #{e.class}: #{e.message}")
          @_rejuvfr_notified = true
        end
      end
    end
  rescue => e
    rejuvfr_log("Hook install failed: #{e.class}: #{e.message}")
  ensure
    $VERBOSE = s
  end
end
