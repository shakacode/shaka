# frozen_string_literal: true

require 'json'

module Shaka
  class Seam
    # Labels seam-check JSON so candidate output cannot be cited as trusted policy.
    class CheckReport
      LOCAL_MODE = 'local/candidate'
      TRUSTED_MODE = 'trusted/ref'
      IMPLICIT_DIAGNOSTIC =
        'this check is local/candidate; it grants no policy or merge authority. ' \
        'Pass --local to make that explicit, or --ref SHA for trusted policy.'

      def self.local(config)
        new(config:, mode: LOCAL_MODE)
      end

      def self.trusted(config, ref:)
        new(config:, mode: TRUSTED_MODE, ref:)
      end

      def self.from_ref(root:, ref:)
        config = TrustedConfigSource.from_ref(root:, ref:)
        mode = Configuration::SettingsPreview.ref(root:) ? 'preview/local' : TRUSTED_MODE
        sha = Configuration.resolve_commit(root:, ref:, label: 'writing style ref')
        writing_style, warning = WritingStyle.optional { WritingStyle.load(root:, sha:) }
        new(config:, mode:, ref:, writing_style:, warning:)
      end

      def self.private_settings(root:, ref:)
        raise Error, '--ref is required for private check' unless ref

        source = Configuration.private_source(root:, ref:)
        raise Error, "Private settings unavailable (#{source.status}): #{source.blockers.join('; ')}" unless
          source.status == 'complete'

        new(config: source.candidate_config, mode: source.mode, ref: source.ref)
      end

      def self.emit(payload)
        puts JSON.pretty_generate(payload)
        0
      end

      def initialize(config:, mode:, ref: nil, writing_style: nil, warning: nil)
        @config = config
        @mode = mode
        @ref = ref
        @writing_style = writing_style
        @writing_style_warning = warning
      end

      def to_h
        warnings = @config.warnings
        payload = @config.to_h.merge('validation' => validation)
        payload['warnings'] = warnings unless warnings.empty?
        payload['writing_style'] = @writing_style if @writing_style
        payload['writing_style_warning'] = @writing_style_warning if @writing_style_warning
        payload
      end

      private

      def validation
        payload = {
          'mode' => @mode,
          'grants_policy' => policy?,
          'grants_merge_authority' => false
        }
        return payload.merge('ref' => @ref, 'trusted_source' => 'absent') if @mode == 'private/local'
        return payload unless policy?

        payload.merge('ref' => @ref, 'sha' => @config.sha)
      end

      def policy? = [TRUSTED_MODE, 'preview/local'].include?(@mode)
    end
  end
end
