require "../../spec_helper"

private class MissingTable < BaseModel
  table :definitely_a_missing_table do
  end
end

private class MissingButSimilarlyNamedTable < BaseModel
  table :uusers do
  end
end

private class MissingView < BaseModel
  view :definitely_a_missing_view do
    column name : String
  end
end

private class MissingButSimilarlyNamedView < BaseModel
  view :admin_userz do
    column name : String
  end
end

include SchemaEnforcerHelpers

describe Avram::SchemaEnforcer::EnsureExistingTable do
  it "raises on missing table" do
    expect_schema_mismatch "wants to use the 'definitely_a_missing_table' table" do
      MissingTable.ensure_correct_column_mappings!
    end
  end

  it "raises on a missing but similarly named table" do
    expect_schema_mismatch "'uusers' table" do
      MissingButSimilarlyNamedTable.ensure_correct_column_mappings!
    end
  end

  it "calls a missing view a view" do
    expect_schema_mismatch "wants to use the 'definitely_a_missing_view' view but it is missing" do
      MissingView.ensure_correct_column_mappings!
    end
  end

  it "does not tell you to create a table for a missing view" do
    expect_schema_mismatch "create the 'definitely_a_missing_view' view" do
      MissingView.ensure_correct_column_mappings!
    end

    ex = expect_raises(Avram::SchemaMismatchError) do
      MissingView.ensure_correct_column_mappings!
    end
    ex.message.to_s.should_not contain("table_for")
    ex.message.to_s.should_not contain("' table")
  end

  it "raises on a missing but similarly named view" do
    expect_schema_mismatch "'admin_users' view" do
      MissingButSimilarlyNamedView.ensure_correct_column_mappings!
    end
  end
end
