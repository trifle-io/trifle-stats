require 'time'

RSpec.describe Trifle::Stats::Nocturnal do
  let(:mock_config) do
    Trifle::Stats::Configuration.new.tap do |config|
      config.time_zone = 'UTC'
      config.beginning_of_week = :monday
    end
  end
  let(:test_time) { Time.parse('2023-03-15 14:30:45 UTC') } # Wednesday

  describe 'DAYS_INTO_WEEK constant' do
    it 'defines correct day mappings' do
      expect(described_class::DAYS_INTO_WEEK).to eq({
        sunday: 0, monday: 1, tuesday: 2, wednesday: 3,
        thursday: 4, friday: 5, saturday: 6
      })
    end
  end

  describe '.timeline' do
    let(:from_time) { Time.parse('2023-03-15 10:00:00 UTC') }
    let(:to_time) { Time.parse('2023-03-15 12:00:00 UTC') }

    it 'generates timeline for hour granularity' do
      result = described_class.timeline(from: from_time, to: to_time, offset: 1, unit: :hour, config: mock_config)

      expect(result).to eq([
        Time.parse('2023-03-15 10:00:00 UTC'),
        Time.parse('2023-03-15 11:00:00 UTC'),
        Time.parse('2023-03-15 12:00:00 UTC')
      ])
    end

    it 'generates timeline for day granularity' do
      from_day = Time.parse('2023-03-15 00:00:00 UTC')
      to_day = Time.parse('2023-03-17 00:00:00 UTC')

      result = described_class.timeline(from: from_day, to: to_day, offset: 1, unit: :day, config: mock_config)

      expect(result).to eq([
        Time.parse('2023-03-15 00:00:00 UTC'),
        Time.parse('2023-03-16 00:00:00 UTC'),
        Time.parse('2023-03-17 00:00:00 UTC')
      ])
    end

    it 'handles single point timeline' do
      result = described_class.timeline(from: from_time, to: from_time, offset: 1, unit: :hour, config: mock_config)

      expect(result).to eq([Time.parse('2023-03-15 10:00:00 UTC')])
    end

    it 're-anchors dynamic segments when they cross their enclosing boundary' do
      result = described_class.timeline(
        from: Time.parse('2023-03-15 10:37:00 UTC'),
        to: Time.parse('2023-03-15 11:10:00 UTC'),
        offset: 33,
        unit: :minute,
        config: mock_config
      )

      expect(result).to eq([
        Time.parse('2023-03-15 10:33:00 UTC'),
        Time.parse('2023-03-15 11:00:00 UTC')
      ])
    end

    it 'uses default config when not provided' do
      allow(Trifle::Stats).to receive(:default).and_return(mock_config)

      result = described_class.timeline(from: from_time, to: to_time, offset: 1, unit: :hour)

      expect(result).to be_an(Array)
      expect(result.length).to eq(3)
    end
  end

  describe '#initialize' do
    it 'sets time and config' do
      nocturnal = described_class.new(test_time, config: mock_config)

      expect(nocturnal.instance_variable_get(:@time)).to eq(test_time)
      expect(nocturnal.instance_variable_get(:@config)).to eq(mock_config)
    end

    it 'works without config' do
      nocturnal = described_class.new(test_time)

      expect(nocturnal.instance_variable_get(:@time)).to eq(test_time)
      expect(nocturnal.instance_variable_get(:@config)).to be_nil
    end
  end

  describe '#config' do
    it 'returns provided config' do
      nocturnal = described_class.new(test_time, config: mock_config)

      expect(nocturnal.config).to eq(mock_config)
    end

    it 'returns default config when not provided' do
      allow(Trifle::Stats).to receive(:default).and_return(mock_config)
      nocturnal = described_class.new(test_time)

      expect(nocturnal.config).to eq(mock_config)
    end
  end

  # The new Nocturnal class has a different API - these methods don't exist anymore
  # describe '#change' do ... end

  # describe '#second' do ... end

  # describe '#next_second' do ... end

  # describe '#minute' do ... end

  # describe '#next_minute' do ... end

  # describe '#hour' do ... end

  # describe '#next_hour' do ... end

  # describe '#day' do ... end

  # describe '#next_day' do ... end

  # describe '#week' do ... end

  # describe '#next_week' do ... end

  # describe '#days_to_week_start' do ... end

  # describe '#month' do ... end

  # describe '#next_month' do ... end

  # describe '#quarter' do ... end

  # describe '#next_quarter' do ... end

  # describe '#year' do ... end

  # describe '#next_year' do ... end

  describe '#floor' do
    let(:nocturnal) { described_class.new(test_time, config: mock_config) }

    it 'floors to hour boundary' do
      result = nocturnal.floor(1, :hour)
      expect(result).to eq(Time.new(2023, 3, 15, 14, 0, 0, 0))
    end

    it 'floors to day boundary' do
      result = nocturnal.floor(1, :day)
      expect(result.hour).to eq(0)
      expect(result.min).to eq(0)
      expect(result.sec).to eq(0)
    end
  end

  describe '#add' do
    let(:nocturnal) { described_class.new(test_time, config: mock_config) }

    it 'adds hours' do
      result = nocturnal.add(2, :hour)
      expect(result).to eq(Time.new(2023, 3, 15, 16, 30, 45, 0))
    end

    it 'adds days' do
      result = nocturnal.add(1, :day)
      expect(result).to eq(Time.new(2023, 3, 16, 14, 30, 45, 0))
    end

    it 'supports negative month offsets and clamps the day' do
      at = Time.parse('2023-03-31 14:30:45 UTC')
      result = described_class.new(at, config: mock_config).add(-1, :month)

      expect(result).to eq(Time.new(2023, 2, 28, 14, 30, 45, 0))
    end
  end

  describe 'daylight saving transitions' do
    let(:dst_config) do
      Trifle::Stats::Configuration.new.tap do |config|
        config.time_zone = 'Europe/Bratislava'
        config.beginning_of_week = :monday
      end
    end
    let(:timezone) { dst_config.tz }

    it 'keeps daily timelines on local midnight across spring daylight saving time' do
      timeline = described_class.timeline(
        from: timezone.local_time(2026, 1, 1),
        to: timezone.local_time(2026, 7, 20, 23, 59, 59),
        offset: 1,
        unit: :day,
        config: dst_config
      )
      tracked_bucket = described_class.new(
        timezone.local_time(2026, 7, 20, 12),
        config: dst_config
      ).floor(1, :day)

      expect(timeline.length).to eq(201)
      expect(timeline[88]).to eq(timezone.local_time(2026, 3, 30))
      expect(timeline.last).to eq(timezone.local_time(2026, 7, 20))
      expect(timeline).to include(tracked_bucket)
      expect(timeline).to all(satisfy { |at| at.hour.zero? })
    end

    it 'represents both occurrences of a repeated fallback hour' do
      timeline = described_class.timeline(
        from: timezone.local_time(2026, 10, 25, 0),
        to: timezone.local_time(2026, 10, 25, 4),
        offset: 1,
        unit: :hour,
        config: dst_config
      )

      expect(timeline.map { |at| [at.hour, at.utc_offset] }).to eq([
        [0, 7200], [1, 7200], [2, 7200], [2, 3600], [3, 3600], [4, 3600]
      ])
    end

    it 're-anchors multi-hour buckets at midnight on a 25-hour day' do
      timeline = described_class.timeline(
        from: timezone.local_time(2026, 10, 25, 0),
        to: timezone.local_time(2026, 10, 26, 0),
        offset: 6,
        unit: :hour,
        config: dst_config
      )

      expect(timeline.map { |at| [at.day, at.hour, at.utc_offset] }).to eq([
        [25, 0, 7200], [25, 5, 3600], [25, 11, 3600],
        [25, 17, 3600], [25, 23, 3600], [26, 0, 3600]
      ])
      expect(timeline).to all(satisfy do |at|
        described_class.new(at, config: dst_config).floor(6, :hour) == at
      end)
    end

    it 'skips the nonexistent spring hour for elapsed hourly buckets' do
      timeline = described_class.timeline(
        from: timezone.local_time(2026, 3, 29, 0),
        to: timezone.local_time(2026, 3, 29, 5),
        offset: 1,
        unit: :hour,
        config: dst_config
      )

      expect(timeline.map { |at| [at.hour, at.utc_offset] }).to eq([
        [0, 3600], [1, 3600], [3, 7200], [4, 7200], [5, 7200]
      ])
    end

    it 'floors an exact weekly boundary using calendar dates' do
      at = timezone.local_time(2026, 4, 6, 0)
      two_week_boundary = timezone.local_time(2026, 3, 30, 0)

      expect(described_class.new(at, config: dst_config).floor(1, :week)).to eq(at)
      expect(described_class.new(two_week_boundary, config: dst_config).floor(2, :week))
        .to eq(two_week_boundary)
    end

    it 'resolves calendar boundaries with the offset valid on the target date' do
      summer = timezone.local_time(2026, 7, 20, 12)
      nocturnal = described_class.new(summer, config: dst_config)

      expect(nocturnal.floor(1, :year)).to eq(timezone.local_time(2026, 1, 1))
      expect(nocturnal.floor(1, :quarter)).to eq(timezone.local_time(2026, 7, 1))
      expect(described_class.new(timezone.local_time(2026, 1, 1), config: dst_config).add(6, :month))
        .to eq(timezone.local_time(2026, 7, 1))
    end

    it 'shifts nonexistent calendar times forward by the transition gap' do
      at = timezone.local_time(2026, 3, 28, 2, 30)

      expect(described_class.new(at, config: dst_config).add(1, :day))
        .to eq(timezone.local_time(2026, 3, 29, 3, 30))
    end

    it 'uses the actual transition size instead of assuming a one-hour gap' do
      lord_howe_config = Trifle::Stats::Configuration.new
      lord_howe_config.time_zone = 'Australia/Lord_Howe'
      lord_howe = lord_howe_config.tz
      at = lord_howe.local_time(2026, 10, 3, 2, 15)

      expect(described_class.new(at, config: lord_howe_config).add(1, :day))
        .to eq(lord_howe.local_time(2026, 10, 4, 2, 45))
    end

    it 'uses the source offset to resolve ambiguous calendar times' do
      summer = timezone.local_time(2026, 10, 24, 2, 30)
      winter = timezone.local_time(2026, 10, 26, 2, 30)

      expect(described_class.new(summer, config: dst_config).add(1, :day))
        .to eq(timezone.local_time(2026, 10, 25, 2, 30, 0, 0, true))
      expect(described_class.new(winter, config: dst_config).add(-1, :day))
        .to eq(timezone.local_time(2026, 10, 25, 2, 30, 0, 0, false))
    end
  end
end
