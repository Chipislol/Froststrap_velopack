using System;
using System.IO;
using Velopack.Logging;
using Velopack.Util;

namespace Velopack
{
    /// <summary>
    /// A delegate type for handling a failed update, see <see cref="VelopackApp.OnUpdateFailed"/>.
    /// </summary>
    public delegate void VelopackUpdateFailedHook(UpdateFailure failure);

    /// <summary>
    /// Why the update binary failed to apply an update. The update binary shows no dialogs, so it leaves this in a
    /// marker file in the packages directory, which <see cref="VelopackApp.Run"/> reports once through
    /// <see cref="VelopackApp.OnUpdateFailed"/>.
    /// </summary>
    public sealed class UpdateFailure
    {
        /// <summary>
        /// File name of the update failure marker, inside the packages directory.
        /// </summary>
        public const string MarkerFileName = ".velopack_update_failed.json";

        /// <summary>
        /// The version that was being applied, if known.
        /// </summary>
        public SemanticVersion? Version { get; }

        /// <summary>
        /// The error message, as logged by the update binary.
        /// </summary>
        public string Message { get; }

        /// <summary>
        /// Creates a new update failure.
        /// </summary>
        public UpdateFailure(SemanticVersion? version, string message)
        {
            Version = version;
            Message = message;
        }

        /// <summary>
        /// Reads and deletes the update failure marker in <paramref name="packagesDir"/>, so each failure is reported
        /// once. A marker that can't be parsed is still deleted, and reported with its raw content as the message.
        /// </summary>
        internal static UpdateFailure? Take(string? packagesDir, IVelopackLogger log)
        {
            if (packagesDir == null) return null;
            var path = Path.Combine(packagesDir, MarkerFileName);
            if (!File.Exists(path)) return null;

            string content;
            try {
                content = File.ReadAllText(path);
            } catch (Exception ex) {
                log.Error(ex, "Failed to read the update failure marker.");
                return null;
            }

            try {
                File.Delete(path);
            } catch (Exception ex) {
                log.Warn(ex, "Failed to delete the update failure marker.");
            }

            UpdateFailureJson? json = null;
            try {
                json = CompiledJson.DeserializeUpdateFailure(content);
            } catch (Exception ex) {
                log.Warn(ex, "Failed to parse the update failure marker, reporting its raw content.");
            }

            if (json?.Message == null) {
                return new UpdateFailure(null, content);
            }

            SemanticVersion.TryParse(json.Version, out var version);
            return new UpdateFailure(version, json.Message);
        }
    }

    /// <summary>
    /// The JSON shape of the marker written by the update binary (see lib-rust's <c>update_failure.rs</c>).
    /// </summary>
    internal sealed class UpdateFailureJson
    {
        public string? Version { get; set; }
        public string? Message { get; set; }
    }
}
