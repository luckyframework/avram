require "../spec_helper"

{% if Fiber.has_constant?(:ExecutionContext) && Fiber::ExecutionContext.has_constant?(:Parallel) && compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
  describe "Avram::Database under a parallel execution context" do
    it "tracks and releases connections correctly across threads" do
      ctx = Fiber::ExecutionContext::Parallel.new("avram-spec", 4)
      errors = Channel(Exception?).new(32)

      begin
        32.times do
          ctx.spawn do
            500.times do |i|
              ConcurrentDatabase.run do |db|
                db.scalar("SELECT 1") if i % 10 == 0
                ConcurrentDatabase.run { |inner| inner.same?(db).should be_true } # nested reuse path
                Fiber.yield
              end
              if i % 10 == 0
                ConcurrentDatabase.transaction do
                  ConcurrentDatabase.run { |db| db.scalar("SELECT 3") }
                end
              end
            end
            errors.send(nil)
          rescue ex
            errors.send(ex)
          end
        end

        failures = Array.new(32) { errors.receive }.compact
        failures.should be_empty
        ConcurrentDatabase.connections.should be_empty
      ensure
        ctx.resize(1)
      end
    end
  end
{% end %}
