require 'rubocop'
require 'rubocop/rspec/support'
require_relative '../../../../rubocop/cop/core/local_assignment_spacing'

RSpec.describe RuboCop::Cop::Core::LocalAssignmentSpacing, :config do
  let(:cop_config) { { 'RenderMethods' => ['render_result'] } }
  let(:other_cops) { { 'Core/GuardClauseSpacing' => { 'GuardMethods' => ['error!'] } } }

  it 'registers an offense for a call right after local assignments and adds the blank line' do
    expect_offense(<<~RUBY)
      def reservation_payment
        event = read_event('checkout/reservation-payment-event')
        topic = event.slice('payment_intent_id')
        trigger(:reservation_payment_events, topic, event)
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set local assignments apart from the statement that follows them with a blank line.

        render json: { accepted: true }
      end
    RUBY

    expect_correction(<<~RUBY)
      def reservation_payment
        event = read_event('checkout/reservation-payment-event')
        topic = event.slice('payment_intent_id')

        trigger(:reservation_payment_events, topic, event)

        render json: { accepted: true }
      end
    RUBY
  end

  it 'keeps a guard clause that uses the assignments right under them' do
    expect_no_offenses(<<~RUBY)
      def handle(records:, fields:)
        return error(:select_one) unless records.one?

        dates = sync_dates(fields)
        return keep_open_error(:invalid_dates) unless dates

        sync(records.first, dates)
      end

      def authenticate!
        expected = ENV.fetch('KEY', '')
        provided = request.headers['Authorization'].to_s
        return if expected.present? && expected == provided

        refuse!
      end

      def self.apply_filter(query, parent)
        start_date = parent.start_date..parent.end_date
        query = query.where(start_date: start_date)
        return query if parent.coordinates.nil?

        query.near(parent.coordinates)
      end
    RUBY
  end

  it 'registers an offense for an assignment a guard clause checks under two or more assignments' do
    expect_offense(<<~RUBY)
      def handle(query:, fields:, **_args)
        selection = resource.class.finance_selection(query, user: current_user)
        payload = finance_payload(fields).merge('selection' => selection)
        result = reconciliation_command('statements_process', payload)
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set the assignment a guard clause checks apart from the assignments before it with a blank line.
        return error(result.failure.message) if result.failure?

        succeed action_t(:scheduled)
      end

      def recalculate(transaction)
        attributes = payload.fetch('attributes')
        overrides = attributes.fetch('overrides')
        # the draft keeps its comment
        draft = Recalculate.new.call(
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set the assignment a guard clause checks apart from the assignments before it with a blank line.
          transaction,
          overrides
        )
        raise draft.failure unless draft.success?

        draft.value!
      end
    RUBY

    expect_correction(<<~RUBY)
      def handle(query:, fields:, **_args)
        selection = resource.class.finance_selection(query, user: current_user)
        payload = finance_payload(fields).merge('selection' => selection)

        result = reconciliation_command('statements_process', payload)
        return error(result.failure.message) if result.failure?

        succeed action_t(:scheduled)
      end

      def recalculate(transaction)
        attributes = payload.fetch('attributes')
        overrides = attributes.fetch('overrides')

        # the draft keeps its comment
        draft = Recalculate.new.call(
          transaction,
          overrides
        )
        raise draft.failure unless draft.success?

        draft.value!
      end
    RUBY
  end

  it 'keeps three assignments together when the guard clause checks an earlier one or several of them' do
    expect_no_offenses(<<~RUBY)
      def handle(fields:)
        dates = sync_dates(fields)
        home = fields.fetch(:home)
        note = fields[:note]
        return keep_open_error(:invalid_dates) unless dates

        sync(home, dates, note)
      end

      def distance(words1, words2)
        common = words1 & words2
        words1 -= common
        words2 -= common
        return 1 if words1.empty? || words2.empty?

        compare(words1, words2)
      end

      def add_homes
        rows = setup_params
        drafts = home_drafts(rows)
        moves = moves(rows)
        return render_homes(drafts, moves) if setup_contract.nil?

        save(drafts, moves)
      end
    RUBY
  end

  it 'registers an offense for a guard clause that checks something else' do
    expect_offense(<<~RUBY)
      def handle(records:, fields:)
        dates = sync_dates(fields)
        return error(:select_one) unless records.one?
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set local assignments apart from the statement that follows them with a blank line.

        sync(records.first, dates)
      end

      def check(fields)
        dates = sync_dates(fields)

        records = load_records
        return if dates.nil?
        ^^^^^^^^^^^^^^^^^^^^ Set local assignments apart from the statement that follows them with a blank line.

        sync(records, dates)
      end
    RUBY

    expect_correction(<<~RUBY)
      def handle(records:, fields:)
        dates = sync_dates(fields)

        return error(:select_one) unless records.one?

        sync(records.first, dates)
      end

      def check(fields)
        dates = sync_dates(fields)

        records = load_records

        return if dates.nil?

        sync(records, dates)
      end
    RUBY
  end

  it 'registers an offense for an instance variable assignment and a final value in a rescued method' do
    expect_offense(<<~RUBY)
      def connect
        token, client = credentials
        attempts ||= 0
        @core = CoreClient.new(token, client)
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set local assignments apart from the statement that follows them with a blank line.
      rescue CoreClient::Failure
        reject
      end
    RUBY

    expect_correction(<<~RUBY)
      def connect
        token, client = credentials
        attempts ||= 0

        @core = CoreClient.new(token, client)
      rescue CoreClient::Failure
        reject
      end
    RUBY
  end

  it 'adds the blank line after a trailing comment and after a heredoc' do
    expect_offense(<<~RUBY)
      def self.report
        changes = attachment_changes #: ::Hash[::String, untyped]
        sql = <<~SQL
          SELECT 1
        SQL
        execute(sql, changes)
        ^^^^^^^^^^^^^^^^^^^^^ Set local assignments apart from the statement that follows them with a blank line.
      end
    RUBY

    expect_correction(<<~RUBY)
      def self.report
        changes = attachment_changes #: ::Hash[::String, untyped]
        sql = <<~SQL
          SELECT 1
        SQL

        execute(sql, changes)
      end
    RUBY
  end

  it 'leaves a method of two one-line statements to TwoLineMethodBody' do
    expect_no_offenses(<<~RUBY)
      def domain_options
        labels = keys.index_with { |key| domain_option_label(key) }
        labels.sort_by(&:last).to_h
      end
    RUBY
  end

  it 'keeps a statement that uses a single one-line assignment right under it' do
    expect_no_offenses(<<~RUBY)
      def screening_items
        return [] unless queues.screenings?

        ranked = rank(queues.screenings)
        ranked.preload(TICKET_PRELOADS).limit(LISTED)
      end

      def events
        events = @actions.flat_map { |action| action_events(action) }
        events.concat(ticket_events) if @ticket

        events.sort_by(&:at)
      end

      def workflows
        workflows = ::Ticket::Workflow.order(:name)
        return workflows if coverage.all_teams?

        workflows.where(team: coverage.teams)
      end

      def day_filter_options(key)
        conditions = DayFilter::CONDITIONS
        conditions += DayFilter::NULL_CONDITIONS if nullable?(key)

        conditions.map { |condition| [condition, key] }
      end

      def handle(records:)
        payment = records.first

        result = create_link(payment)
        if result.failure?
          error result.failure.message
          return keep_modal_open
        end

        succeed
      end

      def reminder_items
        reminders = policy_record&.reminders.to_a
        reminders.map do |reminder|
          item(reminder)
        end
      end
    RUBY
  end

  it 'registers an offense for two assignments, a statement that does not use the assignment and a multi-line assignment' do
    expect_offense(<<~RUBY)
      def listed_items(scope)
        on_time = scope.where.not(id: late_ids)
        ranked = rank(on_time)
        ranked.limit(LISTED)
        ^^^^^^^^^^^^^^^^^^^^ Set local assignments apart from the statement that follows them with a blank line.
      end

      def publish
        record = build_record
        notify_owner
        ^^^^^^^^^^^^ Set local assignments apart from the statement that follows them with a blank line.

        record
      end

      def picker_query(query, term)
        return query unless term

        room = rooms
          .where(home: term)
          .first
        room.photos
        ^^^^^^^^^^^ Set local assignments apart from the statement that follows them with a blank line.
      end
    RUBY

    expect_correction(<<~RUBY)
      def listed_items(scope)
        on_time = scope.where.not(id: late_ids)
        ranked = rank(on_time)

        ranked.limit(LISTED)
      end

      def publish
        record = build_record

        notify_owner

        record
      end

      def picker_query(query, term)
        return query unless term

        room = rooms
          .where(home: term)
          .first

        room.photos
      end
    RUBY
  end

  it 'registers an offense for an assignment the next line reassigns under other assignments' do
    expect_offense(<<~RUBY)
      def handle(request, response)
        kind = request.params[:kind]
        criteria = finance_query_criteria(request, except: %w[kind id])
        result = Query.new.call(kind, criteria)
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set the assignment the next line reassigns apart from the assignments before it with a blank line.
        result = result.fmap do |scope|
          represent(scope.find(request.params[:id]))
        end

        render_result(response, result)
      end
    RUBY

    expect_correction(<<~RUBY)
      def handle(request, response)
        kind = request.params[:kind]
        criteria = finance_query_criteria(request, except: %w[kind id])

        result = Query.new.call(kind, criteria)
        result = result.fmap do |scope|
          represent(scope.find(request.params[:id]))
        end

        render_result(response, result)
      end
    RUBY
  end

  it 'keeps a local reassigned from the start of its run, and one the next line overwrites without reading' do
    expect_no_offenses(<<~RUBY)
      def call(criteria:)
        validate!(criteria)

        scope = model.all
        scope = scope.none unless staff?(criteria)
        scope = filter(scope, criteria)

        Success(scope)
      end

      def totals(rows)
        first = rows.first
        total = first.amount
        total = rows.sum(&:amount)

        [first, total]
      end
    RUBY
  end

  it 'registers an offense for local assignments right after a call or an instance variable assignment' do
    expect_offense(<<~RUBY)
      def execute(command:, payload:)
        @command = command
        owner = payload.fetch('owner_criteria')
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set local assignments apart from the statement before them with a blank line.
        require_staff!(owner)

        receive
      end

      def reverse(charge)
        journal.update(charge)
        group_key = charge.group_key
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set local assignments apart from the statement before them with a blank line.
        record_match(charge, group_key)
      end
    RUBY

    expect_correction(<<~RUBY)
      def execute(command:, payload:)
        @command = command

        owner = payload.fetch('owner_criteria')
        require_staff!(owner)

        receive
      end

      def reverse(charge)
        journal.update(charge)

        group_key = charge.group_key
        record_match(charge, group_key)
      end
    RUBY
  end

  it 'keeps a conditional call to a guard method right under the assignments it checks' do
    expect_no_offenses(<<~RUBY)
      def reverse
        total = refunds.sum(:amount)
        limit = payment.amount
        error! 'Bank refunds exceed the payment' if total > limit

        refund(total)
      end
    RUBY
  end

  it 'registers an offense for a blank line above the final render and sets its result apart' do
    expect_offense(<<~RUBY)
      def handle(request, response)
        payload = json_payload(request)
        result = Issue.new.call(**payload)
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set the assignment the final render uses apart from the assignments before it with a blank line.

        render_result(response, result)
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Keep the final render right under the assignment it uses, without a blank line.
      end
    RUBY

    expect_correction(<<~RUBY)
      def handle(request, response)
        payload = json_payload(request)

        result = Issue.new.call(**payload)
        render_result(response, result)
      end
    RUBY
  end

  it 'keeps the blank line above a final render whose result reassigns the line above' do
    expect_no_offenses(<<~RUBY)
      def handle(request, response)
        kind = request.params[:kind]

        result = Query.new.call(kind)
        result = result.fmap { |scope| represent(scope) }

        render_result(response, result)
      end
    RUBY
  end

  it 'accepts assignments already set apart, and a method of assignments only' do
    expect_no_offenses(<<~RUBY)
      def items
        visible = posts.select(&:placed?)
        ordered = visible.sort_by(&:published_at)

        ordered.reverse
      end

      def assign
        first = 1
        second = 2
      end
    RUBY
  end
end
