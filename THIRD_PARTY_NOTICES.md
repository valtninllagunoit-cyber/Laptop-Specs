# Third-party dependencies and licensing

The project MIT grant covers only owner-controlled original code. It does not relicense dependencies, Windows utilities or SDK/runtime distributions. The owner must confirm rights to all original and incorporated source, including any employment/workplace obligations. Absence of a proprietary header does not prove ownership clearance.

## Application and test dependencies

The application/core projects declare no third-party NuGet PackageReference. They use project references and the .NET Windows Desktop framework. Locked direct/transitive test dependencies are:

| Package | Version | License | Scope |
| --- | --- | --- | --- |
| Microsoft.CodeCoverage | 18.0.1 | MIT | Test only |
| Microsoft.NET.Test.Sdk | 18.0.1 | MIT | Test only |
| Microsoft.TestPlatform.ObjectModel | 18.0.1 | MIT | Test only |
| Microsoft.TestPlatform.TestHost | 18.0.1 | MIT | Test only |
| Newtonsoft.Json | 13.0.3 | MIT | Test only |
| xunit.abstractions | 2.0.3 | Apache-2.0 (upstream; older licenseUrl metadata) | Test only |
| xunit.analyzers | 1.18.0 | Apache-2.0 | Test only |
| xunit.assert | 2.9.3 | Apache-2.0 | Test only |
| xunit.core | 2.9.3 | Apache-2.0 | Test only |
| xunit.extensibility.core | 2.9.3 | Apache-2.0 | Test only |
| xunit.extensibility.execution | 2.9.3 | Apache-2.0 | Test only |
| xunit.runner.visualstudio | 3.1.5 | Apache-2.0 | Test only |
| xunit | 2.9.3 | Apache-2.0 | Test only |

Pester 6.2.0 is a separately restored development dependency, with PowerShell 5.1 minimum in its pinned metadata. It is Apache-2.0 and includes a DiffPlex 1.9.0 subset under MIT. Preserve Pester LICENSE and ThirdPartyNotices if redistributing its module. The proposed public source snapshot does not vendor Pester, NuGet caches, SDKs or runtime binaries. Python's standard library supports the development publication audit; Python is not a technician runtime requirement.

MIT dependencies require retaining their copyright and permission notices. Apache-2.0 redistribution requires the license, applicable attribution/NOTICE, and identification of changed files; its patent terms apply. These development dependencies do not require changing original application code to Apache-2.0. Preserve dependency notices, including public author contacts.

## .NET and Windows distribution

Cached Windows x64 runtime packs are .NET 10.0.15; the SDK is 10.0.404. Many .NET source/runtime assets use MIT, but Windows .NET product distributions also have Microsoft .NET Library terms. Review the exact published artifacts and include all applicable licenses and third-party notices. The engineering packager copies SDK notices; that alone does not establish complete runtime redistribution compliance. Public executable distribution remains blocked pending review.

Windows utilities are invoked on the inspected system, not redistributed. No Microsoft endorsement is implied. Legacy bridge provenance is recorded in `LaptopSpecs.V2/docs-Legacy-Provenance.json`; source ownership still requires owner confirmation. This inventory is not a legal ownership determination.

## Primary references

- [MIT terms](https://choosealicense.com/licenses/mit/)
- [.NET license information](https://github.com/dotnet/core/blob/main/license-information.md)
- [Runtime licensing assets](https://github.com/dotnet/runtime/blob/main/docs/project/licensing-assets.md)
- [Windows .NET Library terms](https://github.com/dotnet/runtime/blob/main/src/installer/pkg/LICENSE-MSFT.TXT)
- [Pester license](https://github.com/pester/Pester/blob/main/LICENSE)
- [Pester and included DiffPlex notices](https://github.com/pester/Pester/blob/main/build.ps1)
- [xUnit abstractions license](https://github.com/xunit/abstractions.xunit/blob/main/license.txt)
- [xUnit Visual Studio adapter](https://github.com/xunit/visualstudio.xunit)
- [VSTest](https://github.com/microsoft/vstest)

The approved project copyright holder is Alex Valentin Llaguno (2026). The project LICENSE does not assert ownership of third-party components or replace their terms.
