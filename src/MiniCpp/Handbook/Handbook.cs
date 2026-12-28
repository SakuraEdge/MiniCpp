using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;
using System.Xml.Linq;

namespace MiniCpp {
    internal sealed class HandbookEntry {
        internal readonly string Group, Command, Title, Note, Code;
        readonly string keywords;

        internal HandbookEntry(string group, XElement item) {
            Group = group;
            Command = (string)item.Attribute("command");
            Title = (string)item.Attribute("title");
            Note = (string)item.Element("Note");
            Code = (string)item.Element("Code");
            if (!Regex.IsMatch(Command ?? "", @"^/[\w-]{1,64}\z") || string.IsNullOrWhiteSpace(Title) ||
                string.IsNullOrWhiteSpace(Note) || string.IsNullOrWhiteSpace(Code) ||
                Title.Length > 60 || Note.Length > 500 || Code.Length > 50000)
                throw new InvalidDataException("手册条目格式不正确。");
            keywords = Title + " " + Command + " " + Group + " " + (string)item.Attribute("keywords");
        }

        internal int Rank(string query, string[] terms) {
            const StringComparison compare = StringComparison.OrdinalIgnoreCase;
            if (Command.Equals(query, compare) || Command.Substring(1).Equals(query, compare) ||
                Title.Equals(query, compare)) return 0;
            if (query.StartsWith("/", compare)) return Command.StartsWith(query, compare) ? 1 : -1;
            if (Title.IndexOf(query, compare) >= 0) return 1;
            int rank = 2;
            foreach (var term in terms) {
                if (keywords.IndexOf(term, compare) >= 0) continue;
                if (Note.IndexOf(term, compare) < 0 && Code.IndexOf(term, compare) < 0) return -1;
                rank = 3;
            }
            return rank;
        }

        public override string ToString() { return Title; }
    }

    internal sealed class Handbook {
        const int MaxBytes = 2 * 1024 * 1024;
        const string Url = "https://raw.githubusercontent.com/SakuraEdge/MiniCpp/handbook/handbook.xml";
        static readonly HttpClient Client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false }) {
            Timeout = TimeSpan.FromSeconds(20), MaxResponseContentBufferSize = MaxBytes
        };
        static string FileName { get { return Path.Combine(Native.DataDir, "handbook.xml"); } }
        static readonly Handbook Basic = Read(typeof(Handbook).Assembly.GetManifestResourceStream("MiniCpp.Handbook.xml"), false);
        readonly List<HandbookEntry> entries = new List<HandbookEntry>();
        internal readonly int Version;
        internal readonly bool Full;

        Handbook(XElement root, bool full) {
            Full = full;
            if (root.Name != "Handbook" || !int.TryParse((string)root.Attribute("version"), out Version) || Version < 1)
                throw new InvalidDataException("无法识别手册版本。");
            var commands = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var group in root.Elements("Group")) {
                string name = (string)group.Attribute("name");
                if (string.IsNullOrWhiteSpace(name) || name.Length > 30) throw new InvalidDataException("分组名称无效。");
                foreach (var item in group.Elements("Entry")) {
                    var entry = new HandbookEntry(name, item);
                    if (!commands.Add(entry.Command) || commands.Count > 1000) throw new InvalidDataException("手册指令重复或过多。");
                    entries.Add(entry);
                }
            }
            if (entries.Count == 0 || full && (entries.Count <= Basic.entries.Count || Basic.entries.Any(x => !commands.Contains(x.Command))))
                throw new InvalidDataException("手册内容不完整。");
        }

        internal IEnumerable<HandbookEntry> Search(string query) {
            query = query.Trim();
            if (query.Length == 0) return entries;
            var terms = query.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            return entries.Select(x => new { Entry = x, Rank = x.Rank(query, terms) })
                .Where(x => x.Rank >= 0).OrderBy(x => x.Rank).Select(x => x.Entry);
        }

        static Handbook Read(Stream stream, bool full) {
            using (stream) {
                if (stream.Length > MaxBytes) throw new InvalidDataException("手册文件过大。");
                using (var reader = XmlReader.Create(stream, new XmlReaderSettings {
                    DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = MaxBytes
                })) return new Handbook(XElement.Load(reader), full);
            }
        }

        internal static Handbook Load(out bool damaged) {
            damaged = false;
            try {
                if (!File.Exists(FileName)) return Basic;
                return Read(new FileStream(FileName, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete), true);
            } catch (Exception ex) {
                if (!(ex is IOException || ex is InvalidDataException || ex is XmlException || ex is UnauthorizedAccessException)) throw;
                damaged = true;
                return Basic;
            }
        }

        internal static async Task<Handbook> UpdateAsync(CancellationToken token) {
            using (var response = await Client.GetAsync(Url, token).ConfigureAwait(false)) {
                response.EnsureSuccessStatusCode();
                var bytes = await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                return await Task.Run(() => Install(bytes, token), token).ConfigureAwait(false);
            }
        }

        static Handbook Install(byte[] bytes, CancellationToken token) {
            var next = Read(new MemoryStream(bytes), true);
            string path = FileName, temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            Directory.CreateDirectory(Native.DataDir);
            using (var mutex = new Mutex(false, @"Local\MiniCpp.Handbook.Writer")) {
                try { if (!mutex.WaitOne(2000)) throw new IOException("手册正在更新。"); } catch (AbandonedMutexException) { }
                try {
                    bool damaged;
                    var current = Load(out damaged);
                    if (current.Full && current.Version >= next.Version) return current;
                    if (next.Version < Basic.Version) throw new InvalidDataException("手册版本过旧。");
                    File.WriteAllBytes(temp, bytes);
                    token.ThrowIfCancellationRequested();
                    if (File.Exists(path)) File.Replace(temp, path, null);
                    else File.Move(temp, path);
                    return next;
                } finally {
                    mutex.ReleaseMutex();
                    if (File.Exists(temp)) File.Delete(temp);
                }
            }
        }
    }
}
