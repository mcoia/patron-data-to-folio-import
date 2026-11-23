#!/usr/bin/perl

use strict;
use warnings;

# use lib qw(lib);
use lib qw(lib patron-data-to-folio-import/lib);

# Imports
use Getopt::Long;
use Data::Dumper;
use MOBIUS::Email;
use MOBIUS::Loghandler;
use JSON;
use MOBIUS::Utils;
use FileService;
use FolioService;
use ParserManager;
use DAO;

our $configFile = "patron-import.conf";
my $help;

our ($conf, $log, $dao, $files, $parserManager, $folio, $jobID, $import, $stage, $test, $initDB, $email, $institution, $debug, $lastJob, $specificFile, $specificModule);

GetOptions(
    "config=s"           => \$configFile,
    "help"               => \$help,
    "import"             => \$import,
    "stage"              => \$stage,
    "test"               => \$test,
    "email=s"            => \$email,
    "institution=i"      => \$institution,
    "specificFile=s"     => \$specificFile,
    "specificModule=s"   => \$specificModule,
    "lastjob"            => \$lastJob,
    "debug"              => \$debug,
    "initDB"             => \$initDB,
)
    or die("Error in command line arguments\nPlease see --help for more information.\n");

getHelpMessage() if (defined $help);

initConf();
initLogger();
checkOptions();
main();

sub main
{

    # Create our main objects
    $dao = DAO->new($conf, $log, $debug, $initDB);
    $jobID = $dao->startJob();
    $files = FileService->new($jobID, $dao, $conf, $log, $debug);
    $folio = FolioService->new($jobID, $debug);
    $parserManager = ParserManager->new($dao, $files, $conf, $log, $jobID, $debug);
    $parserManager->stagePatronRecords() if ($stage);
    $folio->importPatronsForEnabledInstitutions() if ($import);

    $dao->finishJob();
}

sub initConf
{

    my $utils = MOBIUS::Utils->new();

    $conf = $utils->readConfFile($configFile);

    undef $utils;

    exit if ($conf eq "false");

}

sub initLogger
{
    my ($sec, $min, $hour, $mday, $mon, $year) = localtime();
    $year += 1900;
    $mon += 1;

    my $time = sprintf("%04d-%02d-%02d_%02d%02d", $year, $mon, $mday, $hour, $min);

    my $logFileName = $conf->{logfile};
    $logFileName = lc $conf->{logfile} =~ s/\{time\}/_$time/gr if ($conf->{logfile} =~ /\{time\}/);
    $logFileName = "test.log" if(defined($test));

    $log = MOBIUS::Loghandler->new($logFileName);
    $log->truncFile("");
}

sub getHelpMessage
{

    print
        "You can specify
        --config                                      [Path to the config file] If none is specified patron-import.conf is used.
        --stage                                       This will stage patron records
        --import                                      This will load import records into folio.
        --initDB                                      This will initialize the database. All data will be deleted (if any)
        --getFolioUserByUsername                      returns a json users[] array of the folio user using the username as the search parameter
        --getFolioUserByESID                          returns a json users[] array of the folio user using the external system id as the search parameter
        --test                                        Switch to test mode
        --institution                                 Only react to this single Institution ID number (requires --test)
        --specificFile                                Path to a data file, overriding normal file discovery behavior (requires --test)
        --specificModule                              Specify a Perl Module (parser) to use instead of database defined one (requires --test)
        --lastjob                                     Use the last job instead of creating a new one (requires --test)
        --debug                                       Turn on debug output (diverts log output to test.log)
        \n";
    exit;
}

sub checkOptions
{

    # if no args are passed in, then we do everything.
    if (!$stage && !$import)
    {
        $stage = 1;
        $import = 1;
    }

    if (defined($test))
    {
        print "We are working!\n";
        if (defined($institution))
        {
            $dao = DAO->new($conf, $log, $debug);
            my $institutions = $dao->getInstitutionsHashByEnabled();
            my $didSomething = 0;
            foreach(@$institutions)
            {
                if($_->{id} == $institution)
                {
                    # Override the To email address(es) with the user provided test email address
                    $_->{emailsuccess} = $email if (defined($email));

                    # Command line user wants to process this single institution
                    if( !(defined($lastJob)) )
                    {
                        $jobID = $dao->startJob();
                        $files = FileService->new($jobID, $dao, $conf, $log, $debug);
                        $folio = FolioService->new($jobID, $debug);
                        $parserManager = ParserManager->new($dao, $files, $conf, $log, $jobID, $debug);
                        $parserManager->stagePatronRecords($institution, $specificFile, $specificModule) if ($stage);
                        $folio->importPatronsByInstitutionId($institution, $email) if ($import);

                        $dao->finishJob();
                    }
                    else
                    {
                        $jobID = $dao->getLastJobIDForInstitution($institution);
                        $files = FileService->new($jobID, $dao, $conf, $log, $debug);
                        my $importResponseTotals = $dao->getImportResponseTotalsForInstitution($institution, $jobID);
                        print Dumper($_) if $debug;
                        print Dumper($jobID) if $debug;
                        print Dumper($importResponseTotals) if $debug;
                        my @importFailedUsers = ();
                        PatronImportReporter->new($_, $importResponseTotals, \@importFailedUsers, $jobID, $debug)->buildReport()->sendEmail();
                    }

                    $didSomething = 1;
                }
            }
            print "== Provided institution wasn't enabled or doesn't exit ==\n" unless $didSomething;
        }

        exit;
    }


}