# frozen_string_literal: true

require_relative '../error'
require_relative '../post_implementation/risk'
require_relative 'text'
require_relative 'review_focus_list'

module Shaka
  # Renders how carefully to review a PR and where to start: the checkpoint's risk level and what it asks of the
  # reader, the code the implementer flagged, the reviewer's reasons, and a repository's own risk record. The
  # pull's shaka_risk is the assessment the description command read from this head's checkpoint, as merge
  # reads it; only a description is rendered with a pull.
  module RiskReview
    HEADING = '## Risk and review'
    GUIDANCE_OPEN = "<details>\n<summary>What this risk rating means</summary>"
    CHECKPOINT_URL = %r{\Ahttps://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/\d+#issuecomment-\d+\z}
    # A record body folds inside details, so it must not open or close one.
    FOLD_TAG = %r{</?(?:details|summary)\b}i
    BLOCK_MARKUP = /<|```|~~~/
    # A colored mark beside each level lets a reader see it at a glance; the word stays beside it for anyone who
    # cannot tell the colors apart and for plain-text views. Every unrated state shares the blank mark.
    MARK = { 'low' => '🟢', 'medium' => '🟡', 'high' => '🔴' }.freeze
    UNRATED = '⚪'
    # Without the repository's settings the level checks only the packaged areas, which the line under it says.
    DEFAULT_AREAS = 'Shaka read no repository settings, so it checked only its default high-risk areas; an area ' \
                    'the repository adds could raise this level.'

    module_function

    # The lead-line level, or nil when the description carries no checkpoint.
    def lead(content, pull)
      return unless content['checkpoint'].is_a?(Hash)

      level = assessment(pull)&.fetch('level')
      return "#{MARK.fetch(level)} **Risk: #{level.capitalize}**" if level

      "#{UNRATED} **Risk: not rated yet**"
    end

    # Intent's own renderer refuses a missing intent, after this section.
    def render(content, pull)
      intent = content['intent']
      focus = ReviewFocusList.render(intent.is_a?(Hash) ? intent : {}, pull)
      record = record(content['risk_record'])
      rated = assessment(pull)
      return [] unless rated || focus.any? || record.any?

      opening = rated ? level_lines(rated) : ["#{UNRATED} #{unrated(content)}"]
      ["#{HEADING}\n\n#{[*opening, *focus, *(rated ? notes(rated) : []), *record].join("\n\n")}"]
    end

    def checkpoint_rating(rated) = "**Risk rating:** #{rated.fetch('level').capitalize}#{sentence_suffix(rated)}"

    def checkpoint_details(rated, reasons, auto_merge: nil)
      return unfolded_reasons(rated, reasons, auto_merge) if reasons.any? { |reason| !foldable?(reason) }

      recorded = checkpoint_reasons(PostImplementationRisk.heading(rated), rated, reasons)
      ["<details>\n<summary>Risk details</summary>", recorded,
       PostImplementationRisk.footnote(rated), PostImplementationRisk.action(rated), auto_merge, '</details>']
        .compact.join("\n\n")
    end

    # Keep markup in reviewer prose as written and outside new disclosures.
    def foldable?(text) = !text.match?(BLOCK_MARKUP)

    def unfolded_reasons(rated, reasons, auto_merge)
      heading = "#{rated.fetch('level').capitalize}#{sentence_suffix(rated)}"
      [checkpoint_reasons(heading, rated, reasons), PostImplementationRisk.footnote(rated),
       guidance(rated, auto_merge)].join("\n\n")
    end

    def checkpoint_reasons(heading, rated, reasons)
      lines = ["**Risk:** #{heading}", *reasons.map { |reason| "- #{reason}" }]
      lines << "- #{PostImplementationRisk::UNREAD_FILES}" unless rated['paths_read']
      # Older readers copy the bullets from the detailed rating through the policy line.
      lines.join("\n")
    end

    def guidance(rated, auto_merge = nil)
      detail = PostImplementationRisk.heading(rated) if matching_rules?(rated)
      [GUIDANCE_OPEN, detail, PostImplementationRisk.action(rated), auto_merge, '</details>'].compact.join("\n\n")
    end

    def level_lines(rated)
      ["#{MARK.fetch(rated['level'])} #{level_line(rated)}", *(rated['default_areas'] ? [DEFAULT_AREAS] : [])]
    end

    def unrated(content)
      return '**Not rated yet.** No published checkpoint rates this commit.' if content['checkpoint'].is_a?(Hash)

      '**Not rated.** No checkpoint rated this commit.'
    end

    def assessment(pull)
      risk = pull&.dig('shaka_risk')
      risk if risk.is_a?(Hash) && PostImplementationRisk::LEVELS.include?(risk['level'])
    end

    def level_line(rated)
      "**#{rated.fetch('level').capitalize} risk**#{sentence_suffix(rated)}"
    end

    def sentence_suffix(rated)
      return '. The reviewer could not rate this change.' if rated['rating'] == 'unknown'
      return '. Shaka could not check the changed files.' if rated['paths_read'] == false

      '. Repository rules raised the rating.' if rated['rating'] != rated['level'] && matching_rules?(rated)
    end

    def matching_rules?(rated) = rated.fetch('areas_hit').any? || rated.fetch('medium_areas_hit', []).any?

    def notes(rated)
      unread = rated['paths_read'] == false ? [PostImplementationRisk::UNREAD_FILES] : []
      [*unread, *reasons(rated), guidance(rated)]
    end

    # The reasons are the checkpoint reviewer's, labeled as theirs; when an area raised the level, the label says
    # what the reviewer rated instead. A low rating keeps them folded. Otherwise they are quoted, which marks them
    # as another author's words and keeps them out of the prose limits, since the description's author cannot
    # shorten them.
    def reasons(rated)
      reasons = Array(rated['reasons'])
      return [] if reasons.empty?

      list = reasons.map { |reason| "- #{PublicationText.single_line(reason, 'checkpoint risk reason')}" }.join("\n")
      level = rated['level']
      return ["<details>\n<summary>Why low, from the checkpoint</summary>\n\n#{list}\n\n</details>"] if level == 'low'

      ["#{reasons_label(rated, checkpoint(rated['url']))}\n\n#{list.gsub(/^/, '> ')}"]
    end

    def reasons_label(rated, checkpoint)
      rating = rated['rating']
      return "**Why #{rated['level']}**, from the #{checkpoint}:" if rating == rated['level']
      return "**The #{checkpoint} reviewer could not rate it:**" if rating == 'unknown'

      "**The #{checkpoint} reviewer rated it #{rating}:**"
    end

    def checkpoint(url) = url.is_a?(String) && url.match?(CHECKPOINT_URL) ? "[checkpoint](#{url})" : 'checkpoint'

    # A repository's own risk record, such as one its project guidance asks for, folds at the end.
    def record(spec)
      return [] if spec.nil?
      raise Error, 'Publication risk_record must be an object with summary and body.' unless spec.is_a?(Hash)

      unknown = spec.keys - %w[summary body]
      raise Error, "Publication risk_record has unknown fields: #{unknown.join(', ')}." if unknown.any?

      summary = PublicationText.summary_text(spec['summary'], 'risk_record summary')
      body = PublicationText.required(spec['body'], 'risk_record body')
      raise Error, 'Publication risk_record body must not contain details or summary tags.' if body.match?(FOLD_TAG)

      ["<details>\n<summary>#{summary}</summary>\n\n#{body}\n\n</details>"]
    end

    private_class_method :assessment, :unrated, :level_lines, :level_line, :sentence_suffix, :matching_rules?,
                         :unfolded_reasons, :checkpoint_reasons, :notes, :guidance, :reasons, :reasons_label,
                         :checkpoint, :record
  end
end
