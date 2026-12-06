using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>The "All agents" header sums the session logs on this computer. A PC whose agents run elsewhere has none: "—" and a reason, never "0".</summary>
public class TokenTotalTests
{
    /// <summary>The Windows PC of the report: Codex limits are read (the app-server answers), the logs of the last 24 h hold nothing.</summary>
    const string NothingLoggedHere = """
        {"windows":[{"id":"codex:primary","name":"Codex","usedPercent":0,"windowDurationMins":300,"resetsAt":1795857600},
                    {"id":"codex:secondary","name":"Codex","usedPercent":61,"windowDurationMins":10080,"resetsAt":1796200000}],
         "tokens":{"hours":24,"providers":{},"total":{"total":0}},"errors":{}}
        """;

    [Fact]
    public void ZeroLoggedTokensIsADashWithTheReasonNotZero()
    {
        var model = CardModel.From(StatusParser.Parse(NothingLoggedHere), Now, En);
        Assert.Equal("All agents —", model.HeaderLine);
        Assert.DoesNotContain("0", model.HeaderLine!);
        Assert.Equal(En["card.noTokens"], model.TokensLine);
        Assert.Contains("another computer", model.TokensLine!);
    }

    [Fact]
    public void ARealTotalIsStillShownAndKeepsItsTooltip()
    {
        var model = CardModel.From(Load("ok.json"), Now, En);
        Assert.Equal("All agents 766.6M", model.HeaderLine);
        Assert.Equal("Tokens, last 24 h: 766.6M", model.TokensLine);
    }

    [Theory]
    [InlineData(0.0, false)]
    [InlineData(-5.0, false)]
    [InlineData(1.0, true)]
    [InlineData(1234.0, true)]
    public void KnownMeansAFiniteNumberAboveZero(double total, bool known) =>
        Assert.Equal(known, new TokenTotals(24, total).Known);

    [Fact]
    public void ANonFiniteTotalIsNotKnown()
    {
        Assert.False(new TokenTotals(24, double.NaN).Known);
        Assert.False(new TokenTotals(24, double.PositiveInfinity).Known);
    }

    [Fact]
    public void ACliWithoutATokensObjectHasNoHeader()
    {
        var model = CardModel.From(StatusParser.Parse("""{"windows":[],"errors":{"codex":"clientMissing"}}"""), Now, En);
        Assert.Null(model.HeaderLine);
        Assert.Null(model.TokensLine);
    }

    [Fact]
    public void TheReasonIsTranslatedInEveryLanguage()
    {
        foreach (var language in GeneratedStrings.LanguageCodes)
        {
            var loc = new Loc(language);
            var text = loc["card.noTokens"];
            Assert.NotEqual("card.noTokens", text);
            if (language != "en") Assert.NotEqual(En["card.noTokens"], text);
        }
    }
}
