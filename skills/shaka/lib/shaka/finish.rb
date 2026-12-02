# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative 'error'
require_relative 'handoff/wip_note'

module Shaka
  # Plans a finish: Shaka's description region and checkpoint on an open PR written without Shaka,
  # in place. It reads the live PR and decides which steps are due and where fix commits may go;
  # it writes nothing.
  class Finish
    FIELDS = %w[number url state headRefName headRefOid baseRefName headRepository headRepositoryOwner
                isCrossRepository maintainerCanModify labels body closingIssuesReferences].freeze
    LABEL = 'ready-for-shaka'
    # A finish starts from another harness, so these stay unavailable instead of guessed.
    UNAVAILABLE = ['original request', 'task timing', "author's model, effort, and usage"].freeze
    BRANCH = %r{\A[A-Za-z0-9_][A-Za-z0-9._/-]*\z}
    PULL = %r{\Ahttps://github\.com/([^/]+/[^/]+)/pull/(\d+)/?\z}

    def self.run(arguments, runner: Open3.method(:capture3))
      options = parse(arguments)
      return 0 unless options

      pull = read(options.fetch(:repository), options.fetch(:number), runner)
      puts JSON.pretty_generate(new(pull, review: options[:review], screenshots: options[:screenshots]).plan)
      0
    rescue OptionParser::ParseError, JSON::ParserError, SystemCallError, Shaka::Error => e
      warn "shaka: #{e.message}"
      1
    end

    def self.parse(arguments)
      options = {}
      parser = option_parser(options)
      parser.parse!(arguments)
      return puts(parser) if options[:help]

      options.merge(target(arguments, parser))
    end

    def self.option_parser(options)
      OptionParser.new do |flags|
        flags.banner = 'Usage: shaka finish OWNER/REPO NUMBER|PR_URL [--review] [--screenshots]'
        flags.on('--review', 'The prompt asked for review, such as "with review"') { options[:review] = true }
        flags.on('--screenshots', 'The prompt asked for UI evidence, such as "with screenshots"') do
          options[:screenshots] = true
        end
        flags.on('-h', '--help', 'Show usage') { options[:help] = true }
      end
    end

    def self.target(arguments, parser)
      if arguments.one? && (match = arguments.first.match(PULL))
        return { repository: match[1], number: match[2] }
      end
      return { repository: arguments[0], number: arguments[1] } if arguments.length == 2 &&
                                                                   arguments[0].match?(%r{\A[^/\s]+/[^/\s]+\z}) &&
                                                                   arguments[1].match?(/\A\d+\z/)

      raise OptionParser::InvalidArgument, parser.banner
    end

    def self.read(repository, number, runner)
      output, error, status = runner.call('gh', 'pr', 'view', number.to_s, '--repo', repository,
                                          '--json', FIELDS.join(','))
      raise Error, "Cannot read #{repository}##{number}: #{error.strip}" unless status.success?

      JSON.parse(output)
    end

    private_class_method :parse, :option_parser, :target, :read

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
      return unless Handoff::WipNote.extract(@pull['body'])

      raise Error, "#{@pull['url']} has WIP Details, so a Shaka task owns it; resume that task or take it over."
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
