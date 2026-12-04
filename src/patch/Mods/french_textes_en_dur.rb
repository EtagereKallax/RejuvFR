# Textes ecrits en dur dans les scripts (repliques de boss, effets de terrain,
# libelles d'interface) : le jeu les affiche sans passer par _INTL.
# On les fait passer par _INTL_fr_lookup (french_battle_messages.rb) au moment
# de l'affichage ; les traductions sont dans la section ScriptTexts.
# Un texte deja francais ou sans traduction ressort inchange.

def rejuvfr_hardcoded(s)
  return s unless s.is_a?(String) && !s.empty? && defined?(_INTL_fr_lookup)
  _INTL_fr_lookup(s) rescue s
end

Thread.new do
  600.times do
    break if defined?(PokeBattle_Scene) && PokeBattle_Scene.method_defined?(:pbDisplayMessage) &&
             Kernel.respond_to?(:pbMessageDisplay) && respond_to?(:pbDrawTextPositions, true)
    sleep 0.01
  end
  s = $VERBOSE
  $VERBOSE = nil
  begin
    # F12-safe : on retire l'ancien alias avant de reenvelopper la version courante.
    mine = __FILE__
    ours = ->(m) { m.source_location&.first == mine }  # deja enveloppee : ne pas reenvelopper
    Kernel.singleton_class.class_eval do
      next if ours.(Kernel.method(:pbMessageDisplay))
      remove_method(:_orig_pbMessageDisplay_frhc) rescue nil
      alias_method :_orig_pbMessageDisplay_frhc, :pbMessageDisplay
      define_method(:pbMessageDisplay) do |mw, message, *args, **kw, &blk|
        _orig_pbMessageDisplay_frhc(mw, rejuvfr_hardcoded(message), *args, **kw, &blk)
      end
    end

    Object.class_eval do
      next if ours.(Object.instance_method(:pbDrawTextPositions))
      remove_method(:_orig_pbDrawTextPositions_frhc) rescue nil
      alias_method :_orig_pbDrawTextPositions_frhc, :pbDrawTextPositions
      define_method(:pbDrawTextPositions) do |bitmap, textpos|
        textpos = textpos.map { |t| t.is_a?(Array) && t[0].is_a?(String) ? [rejuvfr_hardcoded(t[0])] + t[1..] : t }
        _orig_pbDrawTextPositions_frhc(bitmap, textpos)
      end
      private :pbDrawTextPositions
    end

    PokeBattle_Scene.class_eval do
      [:pbDisplayMessage, :pbDisplayPausedMessage].each do |m|
        next if ours.(instance_method(m))
        orig = :"_orig_#{m}_frhc"
        remove_method(orig) rescue nil
        alias_method orig, m
        define_method(m) { |msg, *args, **kw| send(orig, rejuvfr_hardcoded(msg), *args, **kw) }
      end
    end
  rescue => e
    rejuvfr_log("french_textes_en_dur : #{e.message}") if defined?(rejuvfr_log)
  ensure
    $VERBOSE = s
  end
end
