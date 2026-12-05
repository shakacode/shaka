# frozen_string_literal: true

require_relative '../error'

module Shaka
  class RepositoryConfig
    # The settings format. Shaka 2.0 named each local reviewer by its tool, so version 1 marks
    # settings written for 1.x, which `seam migrate --apply` updates.
    module FormatVersion
      CURRENT = 2
      PREVIOUS = 1

      def self.check!(version)
        return if version == CURRENT
        raise Error, "version must be #{CURRENT}" unless version == PREVIOUS

        raise Error, "version: #{PREVIOUS} is the Shaka 1.x settings format. Run `shaka seam migrate --apply` to " \
                     "update it to version: #{CURRENT}; see skills/shaka/references/migration.md"
      end
    end
  end
end
