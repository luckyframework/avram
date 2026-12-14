require "../spec_helper"

private class UserName < BaseModel
  view :users do
    column id : Int64
    column name : String
  end
end

private class UserNameCopy < BaseModel
  view :users do
    column id : Int64
    column name : String
  end
end

private class UserNickname < BaseModel
  view :users do
    column nickname : String?
  end
end

private class TransactionOwner < BaseModel
  view :transactions do
    column id : Int64
    belongs_to user : User
  end
end

private class UserNameInAnotherDatabase < BaseModel
  view :users do
    column id : Int64
    column name : String
  end

  def self.read_database : Avram::Database.class
    SampleBackupDatabase
  end
end

describe "Avram::Model.from_query" do
  it "is available only on view models" do
    UserName.responds_to?(:from_query).should be_true
    UserNickname.responds_to?(:from_query).should be_true
    Name.responds_to?(:from_query).should be_true
    Avram::Model.responds_to?(:from_query).should be_false
    BaseModel.responds_to?(:from_query).should be_false
    User.responds_to?(:from_query).should be_false
    Transaction.responds_to?(:from_query).should be_false
  end

  it "selects only the target model's columns from an existing table" do
    user = UserFactory.create(&.name("Alice").age(30))
    users = UserQuery.new.age.gte(18)
    names = UserName.from_query(source: users)

    names.should be_a(UserName::BaseQuery)
    names.query.statement.should eq(%(SELECT "users"."id", "users"."name" FROM users WHERE "users"."age" >= $1))
    names.query.args.should eq(users.query.args)
    names.results.map { |name| {name.id, name.name} }.should eq([{user.id, "Alice"}])
    UserName.ensure_correct_column_mappings!
  end

  it "preserves conditions, ordering, limits, and offsets without changing the source" do
    UserFactory.create(&.name("Alice").age(30))
    bob = UserFactory.create(&.name("Bob").age(40))
    UserFactory.create(&.name("Carol").age(50))
    UserFactory.create(&.name("Child").age(10))
    users = UserQuery.new.age.gte(18).name.desc_order.limit(1).offset(1)
    original_statement = users.query.statement
    original_args = users.query.args
    names = UserName.from_query(source: users)

    names.results.map(&.name).should eq([bob.name])
    users.query.statement.should eq(original_statement)
    users.query.args.should eq(original_args)
    users.results.first.should be_a(User)

    names.query.limit(2)

    users.query.statement.should eq(original_statement)
  end

  it "applies DISTINCT to the target fields and supports models without a primary key" do
    UserFactory.create(&.nickname("Same"))
    UserFactory.create(&.nickname("Same"))
    UserFactory.create(&.nickname("Other"))
    users = UserQuery.new.distinct.nickname.asc_order
    nicknames = UserNickname.from_query(source: users)

    nicknames.query.statement.should start_with(%(SELECT DISTINCT "users"."nickname"))
    nicknames.results.map(&.nickname).should eq(["Other", "Same"])
    UserNickname.ensure_correct_column_mappings!
  end

  it "preserves joins and source default conditions" do
    alice = UserFactory.create(&.name("Alice"))
    bob = UserFactory.create(&.name("Bob"))
    transaction = TransactionFactory.create(&.user_id(alice.id))
    TransactionFactory.create(&.user_id(alice.id).soft_deleted_at(Time.utc))
    TransactionFactory.create(&.user_id(bob.id))
    transactions = TransactionQuery.new.join_user(UserQuery.new.name("Alice"))
    owners = TransactionOwner.from_query(source: transactions)

    owners.query.statement.should contain("INNER JOIN users")
    owners.query.statement.should contain(%("transactions"."soft_deleted_at" IS NULL))
    owners.results.map(&.id).should eq([transaction.id])
    owners.query.args.should eq(transactions.query.args)
  end

  it "does not execute queries or copy source preloads and supports target preloads" do
    alice = UserFactory.create(&.name("Alice"))
    TransactionFactory.create(&.user_id(alice.id))
    TransactionFactory.create(&.user_id(alice.id))
    transactions = TransactionQuery.new.preload_user
    Avram::Events::QueryEvent.logged_events.clear
    owners = TransactionOwner.from_query(source: transactions)

    Avram::Events::QueryEvent.logged_events.should be_empty
    owners.preloads.should be_empty
    transactions.preloads.size.should eq(1)

    Avram.temp_config(lazy_load_enabled: false) do
      owners.preload_user.results.each do |owner|
        owner.user.name.should eq("Alice")
      end
    end

    selects = Avram::Events::QueryEvent.logged_events.select(&.query.starts_with?("SELECT"))

    selects.size.should eq(2)
  end

  it "supports empty results and further conditions on the target query" do
    UserFactory.create(&.name("Alice"))
    names = UserName.from_query(source: UserQuery.new)

    names.name("Missing").results.should be_empty
    names.name("Alice").results.size.should eq(1)
  end

  it "accepts a projected query as a source" do
    UserFactory.create(&.name("Alice"))
    names = UserName.from_query(source: UserQuery.new.name("Alice"))
    copied_names = UserNameCopy.from_query(source: names)

    copied_names.results.first.name.should eq("Alice")
  end

  it "rejects a source query from a different table before executing SQL" do
    expect_raises(ArgumentError, "Source query and target model must use the same table") do
      UserName.from_query(source: TransactionQuery.new)
    end
  end

  it "rejects a source query from a different read database" do
    expect_raises(ArgumentError, "Source query and target model must use the same read database class") do
      UserNameInAnotherDatabase.from_query(source: UserQuery.new)
    end
  end

  it "keeps cached results for different target models separate" do
    UserFactory.create(&.name("Alice"))
    names = UserName.from_query(source: UserQuery.new)
    copied_names = UserNameCopy.from_query(source: UserQuery.new)
    names.query.statement.should eq(copied_names.query.statement)
    names.cache_key.should_not eq(copied_names.cache_key)
    Fiber.current.query_cache = LuckyCache::MemoryStore.new

    names.results.first.should be_a(UserName)
    copied_names.results.first.should be_a(UserNameCopy)
    names.results.first.should be_a(UserName)
  end
end
