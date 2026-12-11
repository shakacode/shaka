# frozen_string_literal: true

require 'open3'
require 'yaml'
require_relative '../../../../skills/shaka/lib/shaka/repository_config/reviewer_entry'
require_relative '../../../../skills/shaka/lib/shaka/review_attestation'
require_relative 'review_replay_fixture'

module Shaka
  module Evaluation
    # Names each arm's reviewer so `review run` gives it the settings entry its settings commit holds for it.
    module ReviewReplayReviewer
      CONFIG = '.agents/shaka/config.yml'

      private

      def reviewer_values
        values = %i[baseline candidate].to_h { |arm| [arm, reviewer_value(@options.fetch(arm))] }
        one_model!(*values.values)
        values
      end

      # An entry folds its model's case, so two pinned arm values that differ only in case launch one model.
      def one_model!(baseline, candidate)
        return if baseline == @reviewer || baseline == candidate || !baseline.casecmp?(candidate)

        raise ArgumentError, "Both arms would launch #{baseline}; name models that differ beyond case"
      end

      # `review run` gives a reviewer the settings of the entry its value names, and an entry that names a model
      # matches only CLI/MODEL. Each arm names its model when its settings commit has that entry, and otherwise
      # stays the bare CLI, which takes an entry that names no model, and launches its model with --model.
      # A model no CLI/MODEL value can spell names no entry, so it too launches with --model.
      def reviewer_value(arm)
        pinned = begin
          ReviewAttestation.parse("#{@reviewer}/#{arm.fetch(:model)}")
        rescue Shaka::Error
          nil
        end
        pinned && ReviewAttestation.entry(local_review_agents(arm.fetch(:criteria)), pinned) ? pinned.to_s : @reviewer
      end

      # The entries as `review run` reads them; a commit without settings has none.
      def local_review_agents(ref)
        output, status = Open3.capture2(ReviewReplayFixture::GIT_ENVIRONMENT, 'git', '-C', @source, 'cat-file',
                                        'blob', "#{ref}:#{CONFIG}", err: File::NULL)
        data = YAML.safe_load(output, aliases: false) if status.success?
        review = data['review'] if data.is_a?(Hash)
        RepositoryConfig::ReviewerEntry.normalize(review)['local_review_agents'] if review.is_a?(Hash)
      rescue Psych::Exception => e
        raise ArgumentError, "Invalid #{CONFIG} at #{ref}: #{e.message}"
      end
    end
  end
end
