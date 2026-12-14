"""Read-only, redacted publication audit. Findings are leads, not a proof of no secrets.

Uses Git plumbing to inspect every reachable blob and commit/tag metadata. Never
prints matched values. Run only into a PRIVATE ignored report directory.
"""
import argparse, collections, hashlib, json, os, pathlib, re, subprocess, zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT)
PATTERNS = {
 'credential-token': re.compile(r'\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[A-Z0-9]{16}|AIza[A-Za-z0-9_-]{30,}|sk-[A-Za-z0-9_-]{24,})\b'),
 'private-key': re.compile(r'-----BEGIN (?:RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----'),
 'credential-assignment-review': re.compile(r'''(?i)\b(?:api[_-]?key|client[_-]?secret|password|pwd|access[_-]?token)\s*[:=]\s*["'][^"'\r\n\s]{8,}["']'''),
 'credential-url': re.compile(r'(?i)https://(?:hooks\.slack\.com/services/|(?:discord(?:app)?\.com)/api/webhooks/)[^\s"\']+'),
 'personal-windows-path': re.compile(r'(?i)\b[A-Z]:[\\/]+Users[\\/]+(?!Public\b|Default\b|SYNTHETIC\b|FIXTURE\b|PRIVATE\b|Example\b|test\b)[A-Za-z0-9_. -]+'),
 'email-review': re.compile(r'\b[A-Za-z0-9_.+%-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b'),
 'device-volume-identity-review': re.compile(r'(?i)Volume\{[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\}'),
 'inspection-identity-review': re.compile(r'(?i)\binspection\s*[` :]+[0-9a-f]{12}\b'),
 'device-serial-review': re.compile(r'(?i)\bSN[ _-]+[A-Z0-9]{5,}\b|\b(?:Device Name|TenantId|WorkplaceDeviceId)\s*:\s*[^\s|]+'),
 'connection-string-review': re.compile(r'(?i)(?:Server|Data Source)=[^\r\n]{0,200};[^\r\n]*(?:Password|Pwd)=[^;\r\n]+'),
 'windows-product-key-review': re.compile(r'\b[A-Z0-9]{5}(?:-[A-Z0-9]{5}){4}\b'),
}
def redact_path(path):
    path = re.sub(r'(?i)SN[ _-]+[^/\\]+', 'SN-[redacted]', path)
    return re.sub(r'[\w.+%-]+@[\w.-]+\.[A-Za-z]{2,}', '[email]', path)
def scan(data, scope, path, oid=None):
    text = data.decode('utf-8', 'replace')
    findings = []
    for category, regex in PATTERNS.items():
        for match in regex.finditer(text):
            if category == 'email-review':
                domain = match.group().split('@')[-1].lower()
                if domain.endswith(('.test', '.invalid', '.example')) or domain in {'example.com','example.org','example.net','localhost'}:
                    continue
            findings.append(dict(Scope=scope, File=redact_path(path), Category=category,
                                 Line=text.count('\n',0,match.start())+1, Object=oid))
    if pathlib.PurePosixPath(path).suffix.lower() in {'.md','.txt'}:
        for match in re.finditer(r'(?i)\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b',text):
            findings.append(dict(Scope=scope,File=redact_path(path),Category='document-guid-review',Line=text.count('\n',0,match.start())+1,Object=oid))
    return findings
def dump(path, value):
    path.write_text(json.dumps(value, indent=2), encoding='utf-8')
def main():
    parser=argparse.ArgumentParser();parser.add_argument('--output',required=True);parser.add_argument('--archives',action='store_true')
    args=parser.parse_args();out=pathlib.Path(args.output);out.mkdir(parents=True,exist_ok=True)
    # Output must never be mixed with public source files.
    if 'Evidence' not in out.parts: raise SystemExit('Choose a private Evidence output directory')
    tracked=[p.decode() for p in git('ls-files','-z').split(b'\0') if p]
    commits=git('rev-list','--all').decode().splitlines();objects=collections.defaultdict(set);references=collections.defaultdict(set)
    for commit in commits:
        for row in git('ls-tree','-rz',commit).split(b'\0'):
            if not row:continue
            meta,path=row.split(b'\t',1);mode,kind,oid=meta.decode().split()
            if kind=='blob':objects[oid].add(path.decode());references[oid].add(commit)
    findings=[];binary=[]
    proc=subprocess.Popen(['git','cat-file','--batch'],cwd=ROOT,stdin=subprocess.PIPE,stdout=subprocess.PIPE)
    for oid,paths in objects.items():
        proc.stdin.write((oid+'\n').encode());proc.stdin.flush();header=proc.stdout.readline().decode().split();size=int(header[2]);data=proc.stdout.read(size);proc.stdout.read(1)
        for path in sorted(paths):
            if b'\0' in data[:8192]:binary.append(dict(Object=oid,File=redact_path(path),Bytes=size))
            for finding in scan(data,'reachable-history',path,oid):
                finding['ReachableFromCommits']=sorted(references[oid]);findings.append(finding)
    proc.stdin.close();proc.stdout.close();proc.wait()
    for path in tracked:
        file=ROOT/path
        if file.is_file():findings.extend(scan(file.read_bytes(),'current-tracked',path))
    metadata=[]
    for commit in commits:
        raw=git('show','-s','--format=%an%n%ae%n%cn%n%ce%n%B',commit)
        records=scan(raw,'commit-metadata','[commit metadata]',commit)
        # Names/emails are personal metadata even where not caught by secret patterns.
        fields=raw.decode('utf-8','replace').split('\n',4)
        metadata.append(dict(Commit=commit,AuthorAndCommitterIdentityRequiresOwnerReview=True,
                             AutomationNamedAuthor=fields[0].casefold() in {'codex','openai codex'},
                             AuthorEmailHasPublicDomain=bool(re.search(r'@[^\s]+\.',fields[1])),
                             Findings=records,MessageSHA256=hashlib.sha256(raw.split(b'\n',4)[-1]).hexdigest()))
    tags=[]
    for tag in git('tag','--list').decode().splitlines():
        data=git('cat-file','-p','refs/tags/'+tag)
        tags.append(dict(Tag=redact_path(tag),Findings=scan(data,'tag-metadata','[tag]',tag)))
    ignored=[p.decode() for p in git('ls-files','--others','--ignored','--exclude-standard','-z').split(b'\0') if p]
    untracked=[p.decode() for p in git('ls-files','--others','--exclude-standard','-z').split(b'\0') if p]
    dump(out/'Findings.redacted.json',findings);dump(out/'Commit-Metadata.redacted.json',metadata);dump(out/'Tags.redacted.json',tags)
    dump(out/'Reachable-Blobs.json',[dict(Object=o,Files=sorted(map(redact_path,p)),Commits=sorted(references[o])) for o,p in objects.items()])
    dump(out/'Inventory.private.json',dict(Tracked=tracked,Ignored=ignored,Untracked=untracked,BinaryGitObjects=binary,
        Branches=git('for-each-ref','--format=%(refname:short) %(objectname)','refs/heads').decode().splitlines(),
        Remotes=git('remote').decode().splitlines(),Head=git('rev-parse','HEAD').decode().strip(),Commits=commits,
        Staged=git('diff','--cached','--name-only').decode().splitlines(),Unstaged=git('diff','--name-only').decode().splitlines()))
    releases=[]
    if args.archives:
        archives=sorted(set(ROOT.glob('*.zip'))|set((ROOT/'Build').rglob('*.zip')))
        for archive in archives:
            record=dict(File=archive.relative_to(ROOT).as_posix(),SHA256=hashlib.sha256(archive.read_bytes()).hexdigest(),Findings=[],ManifestChecks=[],Images=[],NativeReports=[],DebugSymbols=[])
            try:
                with zipfile.ZipFile(archive) as z:
                    names=z.namelist();record['Entries']=len(names)
                    for name in names:
                        suffix=pathlib.PurePosixPath(name).suffix.lower()
                        if suffix in {'.png','.jpg','.jpeg'}:record['Images'].append(redact_path(name))
                        if suffix=='.pdb':record['DebugSymbols'].append(redact_path(name))
                        if suffix in {'.pdb','.dll'} and pathlib.PurePosixPath(name).name.startswith('LaptopSpecs'):
                            data=z.read(name)
                            record['Findings'].extend(scan(data,'release-binary',name))
                            username=os.environ.get('USERNAME','').encode()
                            if len(username)>=3 and username.lower() in data.lower():record['Findings'].append(dict(Scope='release-binary',File=redact_path(name),Category='local-username-in-binary',Line=None,Object=None))
                        if re.search(r'(?i)(battery.*\.(html|xml)|dsregcmd.*\.(txt|json)|inspection\.json)',name):record['NativeReports'].append(redact_path(name))
                        if suffix in {'.md','.txt','.json','.ps1','.psm1','.cs','.bat','.config','.xml','.yml','.yaml'} and z.getinfo(name).file_size<8*1024*1024:
                            record['Findings'].extend(scan(z.read(name),'local-release',name))
                    for name in names:
                        if name.replace('\\','/').endswith('Package Manifest.json'):
                            entries=json.loads(z.read(name).decode('utf-8-sig'));base=name.rsplit('/',1)[0]+'/' if '/' in name else ''
                            if isinstance(entries,list):
                                failures=[]
                                for entry in entries:
                                    try:
                                        value=z.read(base+entry['File'].replace('\\','/'))
                                        if len(value)!=entry['Length'] or hashlib.sha256(value).hexdigest().upper()!=entry['SHA256'].upper():failures.append(redact_path(entry['File']))
                                    except (KeyError,ValueError):failures.append('[missing/invalid manifest entry]')
                                record['ManifestChecks'].append(dict(File=redact_path(name),Listed=len(entries),Failures=failures))
            except (OSError,zipfile.BadZipFile,ValueError) as error:record['ErrorType']=type(error).__name__
            releases.append(record)
        dump(out/'Release-Audit.redacted.json',releases)
    summary=dict(TrackedFiles=len(tracked),ReachableCommits=len(commits),UniqueReachableBlobs=len(objects),BinaryGitObjects=len(binary),IgnoredFiles=len(ignored),UntrackedFiles=len(untracked),FindingsByCategory=dict(collections.Counter(f['Category'] for f in findings)),Archives=len(releases),MatchedValuesPrinted=False,HistoryRewritten=False)
    dump(out/'Summary.json',summary);print(json.dumps(summary))
if __name__=='__main__':main()
