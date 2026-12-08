#nullable enable
using Velopack.Core;
using Velopack.Util;

namespace Velopack.Tests;

public class UpdateFailureTests
{
    private readonly ITestOutputHelper _output;

    public UpdateFailureTests(ITestOutputHelper output)
    {
        _output = output;
    }

    [Fact]
    public void TakeReadsTheUpdateBinaryMarkerOnce()
    {
        using var logger = _output.BuildLoggerFor<UpdateFailureTests>();
        using var _ = TempUtil.GetTempDirectory(out var packagesDir);
        var marker = Path.Combine(packagesDir, UpdateFailure.MarkerFileName);
        // the exact format lib-rust's update_failure.rs writes
        File.WriteAllText(marker, "{\n  \"version\": \"2.0.0-beta.1\",\n  \"message\": \"Error applying package: boom\"\n}");

        var failure = UpdateFailure.Take(packagesDir, logger.ToVelopackLogger());

        Assert.NotNull(failure);
        Assert.Equal(SemanticVersion.Parse("2.0.0-beta.1"), failure.Version);
        Assert.Equal("Error applying package: boom", failure.Message);
        Assert.False(File.Exists(marker));
        Assert.Null(UpdateFailure.Take(packagesDir, logger.ToVelopackLogger()));
    }

    [Theory]
    [InlineData("{\"message\":\"no version\"}", null, "no version")]
    [InlineData("{\"version\":\"not-a-version\",\"message\":\"bad version\"}", null, "bad version")]
    [InlineData("not json", null, "not json")]
    public void TakeToleratesMissingVersionAndGarbage(string content, string? expectedVersion, string expectedMessage)
    {
        using var logger = _output.BuildLoggerFor<UpdateFailureTests>();
        using var _ = TempUtil.GetTempDirectory(out var packagesDir);
        File.WriteAllText(Path.Combine(packagesDir, UpdateFailure.MarkerFileName), content);

        var failure = UpdateFailure.Take(packagesDir, logger.ToVelopackLogger());

        Assert.NotNull(failure);
        Assert.Equal(expectedVersion, failure.Version?.ToString());
        Assert.Equal(expectedMessage, failure.Message);
    }

    [Fact]
    public void TakeWithoutMarkerIsNull()
    {
        using var logger = _output.BuildLoggerFor<UpdateFailureTests>();
        using var _ = TempUtil.GetTempDirectory(out var packagesDir);
        Assert.Null(UpdateFailure.Take(packagesDir, logger.ToVelopackLogger()));
        Assert.Null(UpdateFailure.Take(null, logger.ToVelopackLogger()));
    }
}
