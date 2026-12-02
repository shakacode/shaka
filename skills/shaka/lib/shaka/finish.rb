# frozen_string_literal: true

require_relative 'error'
require_relative 'handoff/wip_note'
require_relative 'publication/merge_warning_region'

module Shaka
  # Plans a finish: Shaka's description region and checkpoint on an open PR written without Shaka,
  # in place. It reads the live PR and decides which steps are due and where fix commits may go;
  # it writes nothing.
  class Finish
    FIELDS = %w[number url state headRefName headRefOid baseRefName headRepository headRepositoryOwner
                isCrossRepository maintainerCanModify isDraft labels body closingIssuesReferences].freeze
    LABEL = 'ready-for-shaka'
    # A finish starts from another harness, so these stay unavailable instead of guessed.
    UNAVAILABLE = ['original request', 'task timing', "author's model, effort, and usage"].freeze
    BRANCH = %r{\A[A-Za-z0-9_][A-Za-z0-9._/-]*\z}

    def initialize(pull, review: false, screenshots: false)
      @pull = pull
      @review = review == true
      @screenshots = screenshots == true
    end

    def plan
      refuse!
      { 'pull' => @pull['number'], 'url' => @pull['url'], 'head' => @pull['headRefOid'],
        'base' => @pull['baseRefName'], 'requested_by_label' => labelled?, 'steps' => steps,
        'skipped' => skipped, 'fixes' => fixes, 'merge' => 'never',
        'linked_issues' => Array(@pull['closingIssuesReferences']).filter_map { |issue| issue['number'] },
        'unavailable' => UNAVAILABLE }
    end

    private

    # A finish adds to a PR a person can still merge; a PR a Shaka task owns already has its owner.
    def refuse!
      raise Error, "#{@pull['url']} is #{@pull['state'].to_s.downcase}; a finish needs an open PR." unless
        @pull['state'] == 'OPEN'
      if Handoff::WipNote.extract(@pull['body'])
        raise Error, "#{@pull['url']} has WIP Details, so a Shaka task owns it; resume that task or take it over."
      end
      return unless @pull['isDraft'] && !shaka_draft?

      raise Error, "#{@pull['url']} is a draft, and a ready checkpoint would mark it ready; ask its author to " \
                   'mark it ready first.'
    end

    # A blocked checkpoint turns the PR into a draft under its warning, so finishing again may lift that draft.
    def shaka_draft? = @pull['body'].to_s.include?(MergeWarningRegion::OPEN)

    def labelled? = Array(@pull['labels']).any? { |label| label['name'] == LABEL }

    # In order. The description comes before the checkpoint because the checkpoint reads its content.
    def steps
      ['recover_task', ('review' if @review), ('screenshots' if @screenshots), 'description', 'checkpoint',
       'hand_back'].compact
    end

    def skipped
      { 'local_validation' => 'A finish reads hosted check results instead.',
        'review' => ('Not requested; ask for a finish "with review" to add it.' unless @review),
        'screenshots' => ('Not requested; ask for a finish "with screenshots" to add it.' unless @screenshots) }
        .compact
    end

    # Fix commits go on top of the PR's own branch, never to a new branch or PR, and never rewrite it.
    def fixes
      repository = @pull.dig('headRepository', 'name')
      owner = @pull.dig('headRepositoryOwner', 'login')
      return report_only('The head repository is gone.') unless repository && owner

      if @pull['isCrossRepository'] && @pull['maintainerCanModify'] != true
        return report_only('The PR comes from a fork that does not allow edits from maintainers.')
      end
      return report_only('The branch name has characters Shaka will not pass to Git.') unless plain_branch?

      { 'push' => true, 'repository' => "#{owner}/#{repository}", 'branch' => @pull['headRefName'],
        'clone_url' => "https://github.com/#{owner}/#{repository}.git", 'rewrite' => false }
    end

    # The PR author names the branch, and Git allows shell characters and a leading dash in a name, so only a
    # plain name reaches a command line.
    def plain_branch?
      name = @pull['headRefName'].to_s
      name.match?(BRANCH) && !name.include?('..')
    end

    def report_only(reason) = { 'push' => false, 'reason' => "#{reason} Report each fix on the PR instead." }
  end
end
