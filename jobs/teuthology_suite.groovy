/**
 * Jenkins Job DSL script for trigger-driven teuthology suite execution.
 * Uses separate jobs per branch.
 */

def jobsConfiguration = []

def generateJobs(data) {
    jobsConfiguration.add([
        "name": "teuthology_suite_${data.branch}",
        "displayName": "Teuthology Suite - ${data.branch}",
        "branch": data.branch,
        "suiteName": data.suiteName ?: "",
    ])
}

generateJobs(
    branch: "main"
)

generateJobs(
    branch: "tentacle"
)

for (job in jobsConfiguration) {
    pipelineJob(job.name) {
        displayName(job.displayName)
        description("Runs teuthology suite for ${job.branch} branch.")

        definition {
            cpsScm {
                scm {
                    git {
                        remote {
                            url("https://github.com/vamahaja/ceph-jenkins.git")
                        }
                        branches("main")
                    }
                }
                scriptPath("jobs/pipelines/teuthology_suite/Jenkinsfile")
            }
        }

        parameters {
            stringParam('CEPH_BRANCH', job.branch, 'Ceph branch to run teuthology suite against.')
            stringParam('SUITE_NAME', job.suiteName, 'Teuthology suite name to execute (required; provided by trigger pipeline).')
            stringParam('DISTRO_LIST', 'ubuntu-jammy-default,centos-9-default', 'Comma-separated distro/platform list.')
            stringParam('ARCH_LIST', 'x86_64', 'Comma-separated architecture list.')
            stringParam('PRIORITY', '50', 'Teuthology priority for scheduled jobs.')
            stringParam('CLOUD_TYPE', 'openstack', 'Cloud type for teuthology suite runs.')
        }
    }
}
