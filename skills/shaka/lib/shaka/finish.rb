# frozen_string_literal: true

require_relative 'error'
require_relative 'handoff/wip_note'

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

    # True when a remote URL, HTTPS or SSH, names the repository; GitHub compares owner and name without case.
    REMOTE = %r{\A(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+?)(?:\.git)?/?\z}

    def self.same_repository?(url, repository)
      named = url.to_s.strip[REMOTE, 1]
      !named.nil? && named.casecmp?(repository)
    end

    # `checks` are the head's check runs and commit statuses as `GitHub#rest_checks` rows.
    def initialize(pull, checks: [], review: false, screenshots: false)
      @pull = pull
      @checks = checks
      @review = review == true
      @screenshots = screenshots == true
    end

    def plan
      refuse!
      { 'pull' => @pull['number'], 'url' => @pull['url'], 'head' => @pull['headRefOid'],
        'base' => @pull['baseRefName'], 'requested_by_label' => labelled?, 'steps' => steps,
        'skipped' => skipped, 'hosted_checks' => hosted_checks, 'fixes' => fixes, 'merge' => 'never',
        'linked_issues' => Array(@pull['closingIssuesReferences']).filter_map { |issue| issue['number'] },
        'unavailable' => UNAVAILABLE }
    end

    private

    # Counted for the head the plan names; a finish publishes once nothing is pending.
    def hosted_checks
      counts = @checks.map { |row| row['bucket'] }.tally
      { 'head' => @pull['headRefOid'], 'total' => @checks.size, 'pending' => counts.fetch('pending', 0),
        'counts' => counts,
        'failed' => @checks.select { |row| row['bucket'] == 'fail' }.map { |row| row.slice('name', 'link') } }
    end

    # A finish adds to a PR a person can still merge; a PR a Shaka task owns already has its owner.
    def refuse!
      raise Error, "#{@pull['url']} is #{@pull['state'].to_s.downcase}; a finish needs an open PR." unless
        @pull['state'] == 'OPEN'
      if Handoff::WipNote.extract(@pull['body'])
        raise Error, "#{@pull['url']} has WIP Details, so a Shaka task owns it; resume that task or take it over."
      end
      # Nothing in the body proves who made a draft, so every draft waits for a person to mark it ready.
      return unless @pull['isDraft']

      raise Error, "#{@pull['url']} is a draft, and a ready checkpoint would mark it ready; ask its author to " \
                   'mark it ready first.'
    end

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
