# frozen_string_literal: true

require_relative '../reviewer_selection'

module Shaka
  # Keeps the checkpoint publisher's observed and configured identity distinct.
  module PostImplementationPublisherIdentity
    private

    def identity
      cli, company = checkpoint_cli_and_company
      PublicationText.identity('agent' => cli, 'provider' => company,
                               'model' => headline_model, 'effort' => known(@configuration[3]))
    end

    # The CLI that ran the checkpoint and the company behind it; an unreadable identity
    # keeps the old provider/family split so nothing claims a company it cannot name.
    def checkpoint_cli_and_company
      reviewer = @result['reviewer'].to_s
      return reviewer.split('/', 2).reverse if ReviewerIdentity.legacy?(reviewer)

      parsed = ReviewerSelection.parse(reviewer)
      [parsed['cli'], ReviewerSelection.company(parsed)]
    rescue Error
      (@result['reviewer'] || 'UNKNOWN/UNKNOWN').split('/', 2)
    end

    def checkpoint_cli = checkpoint_cli_and_company.first.to_s.downcase

    def headline_model = known(@configuration[2]) || known(@configuration[1])&.then { |model| "#{model} (configured)" }
  end
end
